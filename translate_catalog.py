#!/usr/bin/env python3
"""Apply zh-Hans, zh-Hant, es, ko, ja, fr, pt-BR, ru and tr translations to the string catalogs.

Chinese lives in `T` below (English -> (Simplified, Traditional)); Spanish lives in
`localization/es_translations.py` (English -> Spanish), Korean in
`localization/ko_translations.py`, Japanese in `localization/ja_translations.py`,
French in `localization/fr_translations.py`, Brazilian Portuguese in
`localization/pt_br_translations.py`, Russian in `localization/ru_translations.py`,
and Turkish in `localization/tr_translations.py`. Each table applies to the
catalog keys it covers. See the corresponding style guides in `localization/`.

    python3 translate_catalog.py            # fill, put keys in Xcode's order, check
    python3 translate_catalog.py --extract  # also let Xcode add the strings its build extracts
    python3 translate_catalog.py --check    # only the check; writes nothing

A run fails when a translated string is shown by the code and its catalog has no entry
for it (`forgotten_keys`): such a string would show in English.
"""

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Translations: English -> (Simplified, Traditional)
T = {
    # Import Into Piru and Export Piru Journal shortcuts
    "Import Into Piru": (
        "导入到 Piru",
        "匯入到 Piru",
    ),
    "Imports a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet into your journal.": (
        "将 Piru 备份、PsychonautWiki Journal 文件或 CSV 电子表格导入你的日记。",
        "將 Piru 備份、PsychonautWiki Journal 檔案或 CSV 試算表匯入你的日記。",
    ),
    "File": (
        "文件",
        "檔案",
    ),
    "A Piru backup, a PsychonautWiki Journal export, or a CSV or TSV spreadsheet": (
        "Piru 备份、PsychonautWiki Journal 导出文件，或 CSV、TSV 电子表格",
        "Piru 備份、PsychonautWiki Journal 匯出檔案，或 CSV、TSV 試算表",
    ),
    "Import ${file} into Piru": (
        "将 ${file} 导入 Piru",
        "將 ${file} 匯入 Piru",
    ),
    "Merge": (
        "合并",
        "合併",
    ),
    "Replace": (
        "替换",
        "取代",
    ),
    "Adds the file's entries to your journal": (
        "把文件中的记录加入你的日记",
        "把檔案中的記錄加入你的日記",
    ),
    "Deletes your journal, then restores the file": (
        "先删除你的日记，再恢复该文件",
        "先刪除你的日記，再還原該檔案",
    ),
    "This deletes your current journal and restores only the file's entries. A copy of the journal is kept in Saved Copies first.": (
        "这会删除你当前的日记，只恢复文件中的记录。删除前会在“已保存的副本”中保留一份日记副本。",
        "這會刪除你目前的日記，只還原檔案中的記錄。刪除前會在「已儲存的副本」中保留一份日記副本。",
    ),
    "Unlock Piru to import a file.": (
        "解锁 Piru 后才能导入文件。",
        "解鎖 Piru 後才能匯入檔案。",
    ),
    "This backup is sealed with a passphrase. Import it in Piru, under Devices & Backup, to enter it.": (
        "此备份由口令加密。请在 Piru 的“设备与备份”中导入它，以输入口令。",
        "此備份以通行碼加密。請在 Piru 的「裝置與備份」中匯入它，以輸入通行碼。",
    ),
    "This file holds other people's doses. Import it in Piru, under Devices & Backup, to choose whose journal each person's doses go into.": (
        "此文件含有其他人的剂量。请在 Piru 的“设备与备份”中导入，以选择每个人的剂量放进谁的日记。",
        "此檔案含有其他人的劑量。請在 Piru 的「裝置與備份」中匯入，以選擇每個人的劑量放進誰的日記。",
    ),
    "This file changes how Piru shows library substances or its source priority. Import it in Piru, under Devices & Backup, to review the change first.": (
        "此文件会改变 Piru 显示物质库中物质的方式或来源优先级。请在 Piru 的“设备与备份”中导入，先查看这些更改。",
        "此檔案會改變 Piru 顯示物質庫中物質的方式或來源優先順序。請在 Piru 的「裝置與備份」中匯入，先查看這些變更。",
    ),
    "This backup holds profiles that need a choice. Import it in Piru, under Devices & Backup, to choose where each goes.": (
        "此备份中的个人资料需要你做出选择。请在 Piru 的“设备与备份”中导入，以选择每份资料的去向。",
        "此備份中的個人檔案需要你做出選擇。請在 Piru 的「裝置與備份」中匯入，以選擇每份檔案的去向。",
    ),
    "Only a Piru backup can replace your journal. Choose Merge to add this file's entries to it.": (
        "只有 Piru 备份可以替换你的日记。请选择“合并”，把此文件的记录加入日记。",
        "只有 Piru 備份可以取代你的日記。請選擇「合併」，把此檔案的記錄加入日記。",
    ),
    "Piru can't tell this sheet's columns, date order or decimal mark on its own. Import it in Piru, under Devices & Backup, to check them.": (
        "Piru 无法自行判断这张表的列、日期顺序或小数点。请在 Piru 的“设备与备份”中导入，以检查这些设置。",
        "Piru 無法自行判斷這張表的欄位、日期順序或小數點。請在 Piru 的「裝置與備份」中匯入，以檢查這些設定。",
    ),
    "Imported ^[%lld entry](inflect: true), %lld already in your journal.": (
        "已导入 %lld 条记录，%lld 条已在你的日记中。",
        "已匯入 %lld 筆記錄，%lld 筆已在你的日記中。",
    ),
    "Imported ^[%lld entry](inflect: true).": (
        "已导入 %lld 条记录。",
        "已匯入 %lld 筆記錄。",
    ),
    "Skipped ^[%lld entry](inflect: true) Piru couldn't read.": (
        "已跳过 %lld 条 Piru 无法读取的记录。",
        "已略過 %lld 筆 Piru 無法讀取的記錄。",
    ),
    "Export Piru Journal": (
        "导出 Piru 日记",
        "匯出 Piru 日記",
    ),
    "Exports your journal as a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet, unencrypted, for a shortcut to save or send.": (
        "将你的日记导出为未加密的 Piru 备份、PsychonautWiki Journal 文件或 CSV 电子表格，供快捷指令保存或发送。",
        "將你的日記匯出為未加密的 Piru 備份、PsychonautWiki Journal 檔案或 CSV 試算表，供捷徑儲存或傳送。",
    ),
    "Export Piru journal as ${format}": (
        "将 Piru 日记导出为 ${format}",
        "將 Piru 日記匯出為 ${format}",
    ),
    "Unlock Piru to export your journal.": (
        "解锁 Piru 后才能导出日记。",
        "解鎖 Piru 後才能匯出日記。",
    ),
    # Personalize sheet: a name that no longer resolves
    "“%@” isn’t in the library or your custom substances anymore.": (
        "“%@”已不在物质库或你的自定义物质中。",
        "「%@」已不在物質庫或你的自訂物質中。",
    ),
    "That didn't work. Check your connection and try again.": (
        "未成功。请检查网络连接后重试。",
        "未成功。請檢查網路連線後再試一次。",
    ),
    "Leave %@'s Journal?": (
        "要退出%@的日记吗？",
        "要退出%@的日記嗎？",
    ),
    # Sync: the Sharing screen
    "Everything": (
        "全部",
        "全部",
    ),
    "%@ sees": (
        "%@ 能看到",
        "%@ 能看到",
    ),
    "Since": (
        "开始于",
        "開始於",
    ),
    "Stop Sharing": (
        "停止共享",
        "停止共享",
    ),
    "Nothing here yet.": (
        "这里还没有内容。",
        "這裡還沒有內容。",
    ),
    "%@'s Journal": (
        "%@的日记",
        "%@的日記",
    ),
    "%@ shares their journal with you": (
        "%@与你共享其日记",
        "%@與你共享其日記",
    ),
    "%@ · since %@": (
        "%1$@ · 自 %2$@ 起",
        "%1$@ · 自 %2$@ 起",
    ),
    "Your journal is on one other device.": (
        "你的日记已在另一台设备上。",
        "你的日記已在另一部裝置上。",
    ),
    "Your journal is on %lld other devices.": (
        "你的日记已在另外 %lld 台设备上。",
        "你的日記已在另外 %lld 部裝置上。",
    ),
    "Waiting for your other device. Open Piru there.": (
        "正在等待你的另一台设备。请在那台设备上打开 Piru。",
        "正在等待你的另一部裝置。請在那部裝置上開啟 Piru。",
    ),
    "Sharing": ("共享", "共享"),
    "On %lld devices": ("已在 %lld 台设备上", "已在 %lld 台裝置上"),
    "Synced %@": ("%@同步", "%@同步"),
    "Your Devices": ("你的设备", "你的裝置"),
    "Added": ("添加时间", "加入時間"),
    "%@ wants to share journals instead": (
        "“%@”想改为共享日记",
        "「%@」想改為共享日記",
    ),
    "Before a Merge": (
        "合并前",
        "合併前",
    ),
    "Before a Merge Was Undone": (
        "撤销合并前",
        "還原合併前",
    ),
    "Don't Share": (
        "不共享",
        "不共享",
    ),
    "No device joins. You each keep your own journal.": (
        "不会有设备加入。你们各自保留自己的日记。",
        "不會有裝置加入。你們各自保留自己的日記。",
    ),
    "Piru couldn't save a copy of this device's journal first, so nothing was merged. Free up storage and try again.": (
        "Piru 无法先保存这台设备日记的副本，因此没有合并任何内容。请释放存储空间后重试。",
        "Piru 無法先儲存這部裝置日記的副本，因此沒有合併任何內容。請釋出儲存空間後再試一次。",
    ),
    "Share with %@": (
        "与“%@”共享",
        "與「%@」共享",
    ),
    "Sharing Instead": (
        "改为共享",
        "改為共享",
    ),
    "Waiting for %@ to accept…": (
        "正在等待 %@ 接受…",
        "正在等待 %@ 接受…",
    ),
    "Waiting for %@ to add this device.": (
        "正在等待“%@”添加这台设备。",
        "正在等待「%@」加入這部裝置。",
    ),
    # Sync: joining a device and the device list
    "Added %@": ("添加于 %@", "加入於 %@"),
    "Paste": ("粘贴", "貼上"),
    "Remove %@?": ("要移除“%@”吗？", "要移除「%@」嗎？"),
    "Device Added": ("已添加设备", "已加入裝置"),
    "Not Added": ("未添加", "未加入"),
    "Nothing was shared with the other device. To add it, start again with a new code.": (
        "没有与另一台设备共享任何内容。要添加它，请用新代码重新开始。",
        "沒有與另一部裝置分享任何內容。要加入它，請用新代碼重新開始。",
    ),
    "Expires in %@": ("%@ 后过期", "%@ 後過期"),
    "They Match": ("一致", "一致"),
    "Add %@?": ("要添加“%@”吗？", "要加入「%@」嗎？"),
    "Check that %@ shows these three words.": (
        "确认“%@”显示的是这三个词。",
        "確認「%@」顯示的是這三個詞。",
    ),
    "A code is a number and three words, like 4 orange tiger lemon.": (
        "代码由一个数字和三个英文单词组成，例如 4 orange tiger lemon。",
        "代碼由一個數字和三個英文單字組成，例如 4 orange tiger lemon。",
    ),
    "The code expired. Start again with a new code.": (
        "代码已过期。请用新代码重新开始。",
        "代碼已過期。請用新代碼重新開始。",
    ),
    "The code didn't work. Start again with a new code.": (
        "代码无效。请用新代码重新开始。",
        "代碼無效。請用新代碼重新開始。",
    ),
    "Joined": ("已加入", "已加入"),
    "Code": ("代码", "代碼"),
    "Join": ("加入", "加入"),
    "Scan Code": ("扫描代码", "掃描代碼"),
    "library.common": ("常见", "常見"),
    "alcohol.strength": ("浓度", "濃度"),
    "In parentheses: estimated blood alcohol, based on %@": (
        "括号内：估算的血液酒精浓度，按 %@ 计算",
        "括號內：估算的血液酒精濃度，按 %@ 計算",
    ),
    "In parentheses: estimated blood alcohol": (
        "括号内：估算的血液酒精浓度",
        "括號內：估算的血液酒精濃度",
    ),
    "Add Your Weight": ("添加你的体重", "新增你的體重"),
    "%@ of %@ %@ remaining, estimated blood alcohol %@": (
        "剩 %1$@，共 %2$@ %3$@，估算血液酒精浓度 %4$@",
        "剩 %1$@，共 %2$@ %3$@，估算血液酒精濃度 %4$@",
    ),
    "Additional source context": ("补充来源背景", "補充來源背景"),
    # substance.wiki dose references (read-only evidence).
    "substance.wiki dose references": ("substance.wiki 剂量参考", "substance.wiki 劑量參考"),
    "These dose references have been withdrawn. No bands are shown.": (
        "这些剂量参考已撤回，不显示任何区间。",
        "這些劑量參考已撤回，不顯示任何區間。",
    ),
    "These proposed bands are editorial hypotheses. Human observations do not establish population-wide intensity bands or a safe upper limit.": (
        "这些拟议区间是编辑假设。人体观察不能确立适用于总体的强度区间或安全上限。",
        "這些擬議區間是編輯假設。人體觀察不能確立適用於總體的強度區間或安全上限。",
    ),
    "Published units": ("来源公布的单位", "來源公布的單位"),
    "Population and limits": ("人群与局限", "族群與限制"),
    "Excluded from calculations by the source.": (
        "来源明确排除其用于计算。",
        "來源明確排除其用於計算。",
    ),
    "All evidence and source context": ("全部证据与来源背景", "全部證據與來源背景"),
    "Provisional human reference · editorial hypotheses": (
        "暂定人体参考 · 编辑假设",
        "暫定人體參考 · 編輯假設",
    ),
    "Published dose reference": ("已发表的剂量参考", "已發表的劑量參考"),
    "Confidence: %@": ("可信度：%@", "可信度：%@"),
    "Source explanation": ("来源说明", "來源說明"),
    "No supporting sources or observations are linked to this band.": (
        "此区间未关联支持来源或观察。",
        "此區間未關聯支持來源或觀察。",
    ),
    "Human observation": ("人体观察", "人體觀察"),
    "Reported amount": ("报告的用量", "報告的用量"),
    "Population and context": ("人群与背景", "族群與背景"),
    "Chemical form": ("化学形式", "化學形式"),
    "Observed effects": ("观察到的效应", "觀察到的效應"),
    "Adverse effects": ("不良效应", "不良效應"),
    "Source date": ("来源日期", "來源日期"),
    "Source revision": ("来源版本", "來源版本"),
    "Source context": ("来源背景", "來源背景"),
    "Citation": ("文献引用", "文獻引用"),
    "Source location": ("来源位置", "來源位置"),
    "Source link unavailable": ("来源链接不可用", "來源連結無法使用"),
    "Warnings": ("警示", "警示"),
    "Source-supported": ("有来源支持", "有來源支持"),
    "Low-confidence reference": ("低可信度参考", "低可信度參考"),
    "Editorial hypothesis": ("编辑假设", "編輯假設"),
    "Unverified legacy reference": ("未经验证的既有参考", "未經驗證的既有參考"),
    "Status not specified": ("状态未注明", "狀態未註明"),
    "Not specified": ("未注明", "未註明"),
    "Not reported": ("未报告", "未報告"),
    "Historical self-experiment": ("历史自我实验", "歷史自我實驗"),
    "Historical summary": ("历史综述", "歷史綜述"),
    "Clinical trial": ("临床试验", "臨床試驗"),
    "Unverified personal report": ("未经验证的个人报告", "未經驗證的個人報告"),
    "Primary source · full text reviewed": ("一手来源 · 已审阅全文", "第一手來源 · 已審閱全文"),
    "Primary source · abstract reviewed": ("一手来源 · 已审阅摘要", "第一手來源 · 已審閱摘要"),
    "First-person report": ("第一人称报告", "第一人稱報告"),
    "Bar: participant range; dot: mean.": (
        "横条：参与者范围；圆点：均值。",
        "橫條：參與者範圍；圓點：平均值。",
    ),
    # substance.wiki reference timings
    "substance.wiki timelines": ("substance.wiki 时间线", "substance.wiki 時間軸"),
    "Route unknown": ("给药途径未知", "給藥途徑未知"),
    "Reference %lld": ("参考 %lld", "參考 %lld"),
    "Read source context": ("阅读来源背景", "閱讀來源背景"),
    "Partial timing data": ("部分时间数据", "部分時間資料"),
    "After-effects": ("后续效应", "後續效應"),
    "Reported total": ("报告的总时长", "報告的總時長"),
    "Units unknown": ("单位未知", "單位未知"),
    "Study timeline": ("研究时间线", "研究時間軸"),
    "Study statistics describe this condition, not a prediction of your session. The maximum response is a time point, not a peak plateau.": (
        "研究统计数据描述这一实验条件，不能预测你的体验。最大反应是一个时间点，而非峰值平台期。",
        "研究統計資料描述這一實驗條件，不能預測你的體驗。最大反應是一個時間點，而非峰值平台期。",
    ),
    "Study dose (µg base)": ("研究剂量（µg，游离碱）", "研究劑量（µg，游離鹼）"),
    "Participants: %lld": ("参与者：%lld", "參與者：%lld"),
    "Response threshold (% of individual maximum)": (
        "反应阈值（个人最大值的百分比）",
        "反應閾值（個人最大值的百分比）",
    ),
    "Active duration: onset to offset": ("作用时长：起效至消退", "作用時長：起效至消退"),
    "Study article": ("研究论文", "研究論文"),
    "Study data table": ("研究数据表", "研究資料表"),
    "Mean ± SD": ("均值 ± 标准差", "平均值 ± 標準差"),
    "Participant range": ("参与者范围", "參與者範圍"),
    "This source entry has a recorded timing or route concern.": (
        "此来源条目存在已记录的时间或给药途径问题。",
        "此來源條目存在已記錄的時間或給藥途徑問題。",
    ),
    "Published timing": (
        "已发表的时间",
        "已發表的時間",
    ),
    "Anecdotal timing": (
        "个人报告的时间",
        "個人報告的時間",
    ),
    "Extrapolated, not validated": (
        "外推估计，未经验证",
        "外推估計，未經驗證",
    ),
    "Plasma model (illustrative)": (
        "血浆模型（示意）",
        "血漿模型（示意）",
    ),
    "Reference timing chart for one administration. Inferred or unknown phases are not used to predict your session.": (
        "单次用药的参考时间图。推断或未知的阶段不会用于预测你的体验。",
        "單次用藥的參考時間圖。推斷或未知的階段不會用於預測你的體驗。",
    ),
    "Modeled drug level in plasma, which is not the same as felt effects. It is not used to predict your session.": (
        "模型估算的血浆药物浓度，与主观感受到的效果不同。它不会用于预测你的体验。",
        "模型估算的血漿藥物濃度，與主觀感受到的效果不同。它不會用於預測你的體驗。",
    ),
    "Confidence": (
        "可信度",
        "可信度",
    ),
    "Low to moderate": (
        "低至中等",
        "低至中等",
    ),
    "Very low": (
        "很低",
        "很低",
    ),
    "Analyte": (
        "检测物",
        "檢測物",
    ),
    "Model time to peak level": (
        "模型达峰时间",
        "模型達峰時間",
    ),
    "Model half-life": (
        "模型半衰期",
        "模型半衰期",
    ),
    "seconds": (
        "秒",
        "秒",
    ),
    "Time since administration": (
        "自用药起计时",
        "自用藥起計時",
    ),
    "Endpoint: modeled “any drug effect” rating on a visual analog scale": (
        "终点：模型估算的“任何药物效应”视觉模拟量表评分",
        "終點：模型估算的「任何藥物效應」視覺類比量表評分",
    ),
    # Hebi Arcade: the cabinet you get by tapping the backdrop's ship
    "Score": ("得分", "得分"),
    "Best": ("最高分", "最高分"),
    "Game over": ("游戏结束", "遊戲結束"),
    "Leave the game": ("退出游戏", "退出遊戲"),
    "Drag to fly, double-tap to roll": ("拖动来飞行，双击来翻滚", "拖曳來飛行，點兩下來翻滾"),
    "Wide!": ("散射！", "散射！"),
    "Wider!": ("更广！", "更廣！"),
    "Wingmen!": ("僚机！", "僚機！"),
    "Shields!": ("护盾！", "護盾！"),
    "Extra roll!": ("多一次翻滚！", "多一次翻滾！"),
    "Bomb!": ("炸弹！", "炸彈！"),
    "Laser!": ("激光！", "雷射！"),
    "Snake charmed!": ("蛇被驯服了！", "蛇被馴服了！"),
    "Speed!": ("加速！", "加速！"),
    "Ghost!": ("幽灵！", "幽靈！"),
    "Magnet!": ("磁铁！", "磁鐵！"),
    "Slow-mo!": ("慢动作！", "慢動作！"),
    "Maze!": ("迷宫！", "迷宮！"),
    "Rivals!": ("对手来了！", "對手來了！"),
    "Time attack!": ("限时挑战！", "限時挑戰！"),
    "Paused": ("已暂停", "已暫停"),
    "Pause the game": ("暂停游戏", "暫停遊戲"),
    # Hebi Arcade: Kurage Rush's rules
    "Calm again!": ("又平静了！", "又平靜了！"),
    "A snake": ("一条蛇", "一條蛇"),
    "A greedy snake!": ("贪吃的蛇！", "貪吃的蛇！"),
    "A shy snake": ("害羞的蛇", "害羞的蛇"),
    "A vengeful snake!": ("记仇的蛇！", "記仇的蛇！"),
    "Missiles!": ("导弹！", "飛彈！"),
    "More missiles!": ("更多导弹！", "更多飛彈！"),
    "Piercing!": ("穿透！", "穿透！"),
    "Deeper!": ("更深！", "更深！"),
    "Orbitals!": ("环绕球！", "環繞球！"),
    "More orbitals!": ("更多环绕球！", "更多環繞球！"),
    "Plating held!": ("装甲撑住了！", "裝甲撐住了！"),
    "Graze bomb!": ("擦弹炸弹！", "擦彈炸彈！"),
    "Bomb +1!": ("炸弹 +1！", "炸彈 +1！"),
    "Deathbomb!": ("决死炸弹！", "決死炸彈！"),
    "Bomb": ("炸弹", "炸彈"),
    "Graze %lld": ("擦弹 %lld", "擦彈 %lld"),
    "Hold another finger to focus": ("再按住一根手指即可集中", "再按住一根手指即可集中"),
    "the invaders, landing": ("着陆的入侵者", "著陸的入侵者"),
    "a saucer's tractor beam": ("飞碟的牵引光束", "飛碟的牽引光束"),
    "a diving invader": ("俯冲的入侵者", "俯衝的入侵者"),
    "one of Bitjelly's brood": ("Bitjelly 的小水母", "Bitjelly 的小水母"),
    "a red raider": ("红色突击机", "紅色突擊機"),
    "the snake": ("蛇", "蛇"),
    "a rival snake": ("对手的蛇", "對手的蛇"),
    "Bitjelly herself": ("Bitjelly 本尊", "Bitjelly 本尊"),
    "an invader's bomb": ("入侵者的炸弹", "入侵者的炸彈"),
    "Bitjelly's bullets": ("Bitjelly 的弹幕", "Bitjelly 的彈幕"),
    "a stray bullet": ("流弹", "流彈"),
    "The Abductor!": ("诱拐者！", "誘拐者！"),
    "Ryūjin!": ("龙神！", "龍神！"),
    "Orochi!": ("大蛇！", "大蛇！"),
    "Spell Card Bonus!": ("符卡奖励！", "符卡獎勵！"),
    "Bonus Failed": ("奖励失败", "獎勵失敗"),
    "Rush cleared!": ("全关通过！", "全關通過！"),
    "Jelly Sign 「Pulse of the Deep」": ("水母符「深海脉动」", "水母符「深海脈動」"),
    "Sting Sign 「Thousand Tendrils」": ("刺符「千条触手」", "刺符「千條觸手」"),
    "Brood Sign 「Parade of Little Jellies」": ("眷属符「小水母大游行」", "眷屬符「小水母大遊行」"),
    "Dragon Sign 「Coiling Heavens」": ("龙符「盘绕天穹」", "龍符「盤繞天穹」"),
    "Storm Sign 「Rain of the Dragon King」": ("岚符「龙王之雨」", "嵐符「龍王之雨」"),
    "Tide Sign 「Ebb and Flow」": ("潮符「潮涨潮落」", "潮符「潮漲潮落」"),
    "Serpent Sign 「Eight Valleys, Eight Hills」": ("蛇符「八谷八峰」", "蛇符「八谷八峰」"),
    "Sake Sign 「Eight Vats of Sake」": ("酒符「八坛美酒」", "酒符「八罈美酒」"),
    "「Kusanagi」": ("「草薙」", "「草薙」"),
    "Abduct Sign 「Close Encounter」": ("诱拐符「近距离接触」", "誘拐符「近距離接觸」"),
    "Saucer Sign 「Crop Circles」": ("飞碟符「麦田怪圈」", "飛碟符「麥田怪圈」"),
    "「Mothership Down」": ("「母舰坠落」", "「母艦墜落」"),
    "the Abductor's hull": ("诱拐者的船体", "誘拐者的船體"),
    "a laser curtain": ("激光幕", "雷射幕"),
    "Ryūjin's coils": ("龙神的身躯", "龍神的身軀"),
    "Orochi's jaws": ("大蛇的巨口", "大蛇的巨口"),
    "Orochi's breath": ("大蛇的吐息", "大蛇的吐息"),
    "the Abductor's bullets": ("诱拐者的弹幕", "誘拐者的彈幕"),
    "Ryūjin's storm": ("龙神的风暴", "龍神的風暴"),
    "Orochi's venom": ("大蛇的毒液", "大蛇的毒液"),
    "Easy": ("简单", "簡單"),
    "Normal": ("普通", "普通"),
    "Hard": ("困难", "困難"),
    "Lunatic": ("疯狂", "瘋狂"),
    "Five lives, slower fire, a lazier snake.": (
        "五条命，敌弹更慢，蛇也更懒。",
        "五條命，敵彈更慢，蛇也更懶。",
    ),
    "The arcade as it was made to play.": ("街机本来的玩法。", "街機本來的玩法。"),
    "Faster, meaner, and it pays half again.": (
        "更快、更狠，奖励多一半。",
        "更快、更狠，獎勵多一半。",
    ),
    "The top difficulty. Pays double.": ("最高难度。奖励翻倍。", "最高難度。獎勵翻倍。"),
    "Hull": ("船体", "船體"),
    "Plating": ("装甲", "裝甲"),
    "Arsenal": ("军械库", "軍械庫"),
    "Rolls": ("翻滚", "翻滾"),
    "Trigger": ("扳机", "扳機"),
    "Laser": ("激光", "雷射"),
    "Payload": ("弹头", "彈頭"),
    "Capacity": ("容量", "容量"),
    "Magnet": ("磁铁", "磁鐵"),
    "Lucky": ("幸运", "幸運"),
    "Bounty": ("赏金", "賞金"),
    "Head start": ("抢先起步", "搶先起步"),
    "Escort": ("护航", "護航"),
    "Armored escort": ("装甲护航", "裝甲護航"),
    "Bubble": ("护罩", "護罩"),
    "One more life to start with.": ("开局多一条命。", "開局多一條命。"),
    "A hit that keeps your power-ups. Refills every third wave.": (
        "挨一下也不丢强化。每三波补满。",
        "挨一下也不丟強化。每三波補滿。",
    ),
    "One more bomb to start with, and after every life.": (
        "开局以及每次丢命后多一枚炸弹。",
        "開局以及每次丟命後多一枚炸彈。",
    ),
    "One more roll, every life.": ("每条命多一次翻滚。", "每條命多一次翻滾。"),
    "Fire a little faster.": ("射速快一点。", "射速快一點。"),
    "The laser lasts two seconds longer.": ("激光多持续两秒。", "雷射多持續兩秒。"),
    "Missile blasts reach a fifth further.": (
        "导弹爆炸范围扩大五分之一。",
        "飛彈爆炸範圍擴大五分之一。",
    ),
    "Your shield holds one more layer.": ("护盾多一层。", "護盾多一層。"),
    "Catch capsules from further off.": ("从更远处吸取胶囊。", "從更遠處吸取膠囊。"),
    "The rare heart turns up more often.": ("稀有的爱心更常出现。", "稀有的愛心更常出現。"),
    "Bursting the fruit pays 1,000 more.": ("打爆果实多得 1,000 分。", "打爆果實多得 1,000 分。"),
    "Take off with a three-way spread.": ("开局自带三向散射。", "開局自帶三向散射。"),
    "Take off with both wingmen.": ("开局自带两架僚机。", "開局自帶兩架僚機。"),
    "Wingmen always arrive shielded.": ("僚机到场时总带护盾。", "僚機到場時總帶護盾。"),
    "Take off inside a shield.": ("开局自带护盾。", "開局自帶護盾。"),
    "Shield": ("护盾", "護盾"),
    "Wider": ("更广", "更廣"),
    "Wingmen": ("僚机", "僚機"),
    "Missiles": ("导弹", "飛彈"),
    "Pierce": ("穿透", "穿透"),
    "Orbitals": ("环绕球", "環繞球"),
    "Two rolls": ("两次翻滚", "兩次翻滾"),
    "Quick trigger": ("快速扳机", "快速扳機"),
    "Long laser": ("长效激光", "長效雷射"),
    "Sleepy snake": ("犯困的蛇", "犯睏的蛇"),
    "Your next two hits keep your power-ups.": (
        "接下来两次被击中不丢强化。",
        "接下來兩次被擊中不丟強化。",
    ),
    "A bubble that takes a hit.": ("替你挡一下的护罩。", "替你擋一下的護罩。"),
    "One more step of spread.": ("散射再升一级。", "散射再升一級。"),
    "Two ships on your flanks.": ("两翼各一架战机。", "兩翼各一架戰機。"),
    "Homing rockets that burst.": ("会爆炸的追踪火箭。", "會爆炸的追蹤火箭。"),
    "Shots go through their first enemy.": ("子弹穿透第一个敌人。", "子彈穿透第一個敵人。"),
    "Orbs that circle you and swat bullets.": (
        "绕着你转、拍掉子弹的光球。",
        "繞著你轉、拍掉子彈的光球。",
    ),
    "Two more rolls now.": ("立刻多两次翻滚。", "立刻多兩次翻滾。"),
    "Fire 15% faster for the run.": ("本局射速提高 15%。", "本局射速提高 15%。"),
    "Lasers last three seconds longer.": ("激光多持续三秒。", "雷射多持續三秒。"),
    "The snake moves 15% slower.": ("蛇的速度减慢 15%。", "蛇的速度減慢 15%。"),
    "Slow": ("慢", "慢"),
    "Fast": ("快", "快"),
    "Drag speed": ("拖动速度", "拖曳速度"),
    "Enemy bullets": ("敌方子弹", "敵方子彈"),
    "Slower bullets start with the next run. A run with them sets no best.": (
        "减速子弹从下一局开始生效。使用后该局不计最高分。",
        "減速子彈從下一局開始生效。使用後該局不計最高分。",
    ),
    "Drag anywhere to fly. The ship follows your finger from a little way off.": (
        "在任意位置拖动来飞行。飞船会隔着一点距离跟随你的手指。",
        "在任意位置拖曳來飛行。飛船會隔著一點距離跟隨你的手指。",
    ),
    "Your ship fires on its own. Shoot down the invaders!": (
        "飞船会自动开火。击落入侵者！",
        "飛船會自動開火。擊落入侵者！",
    ),
    "Double-tap to roll: nothing can hit you while you spin. Hold another finger to focus: slower, tighter, hitbox showing.": (
        "双击翻滚：旋转时什么都打不到你。再按住一根手指即可集中：更慢、更密，并显示判定点。",
        "點兩下翻滾：旋轉時什麼都打不到你。再按住一根手指即可集中：更慢、更密，並顯示判定點。",
    ),
    "Catch the capsule. Shoot it first and it turns into the next power-up.": (
        "接住胶囊。先打它一下，它会变成下一种强化。",
        "接住膠囊。先打它一下，它會變成下一種強化。",
    ),
    "The blinking square is the snake's fruit. Shoot it… if you dare.": (
        "闪烁的方块是蛇的果实。有胆就打它……",
        "閃爍的方塊是蛇的果實。有膽就打它……",
    ),
    "Now the snake hunts you! Catch the heart to calm it, or lead it into its own tail.": (
        "现在蛇在追你！接住爱心让它平静，或者引它撞上自己的尾巴。",
        "現在蛇在追你！接住愛心讓它平靜，或者引牠撞上自己的尾巴。",
    ),
    "That's everything! The first boss waits on wave 6. Good luck.": (
        "就这些！第一个头目在第 6 波等你。祝你好运。",
        "就這些！第一個頭目在第 6 波等你。祝你好運。",
    ),
    "Resume": ("继续", "繼續"),
    "New run": ("新的一局", "新的一局"),
    "Daily run": ("每日挑战", "每日挑戰"),
    "Today's best %@": ("今日最高 %@", "今日最高 %@"),
    "Hangar": ("机库", "機庫"),
    "Trainer": ("训练", "訓練"),
    "How to play": ("玩法说明", "玩法說明"),
    "Easier": ("降低难度", "降低難度"),
    "Harder": ("提高难度", "提高難度"),
    "Best %@": ("最高分 %@", "最高分 %@"),
    "Cleared": ("已通关", "已通關"),
    "%lld coins": ("硬币：%lld", "硬幣：%lld"),
    "Coins come from every run. What they buy starts with your next one.": (
        "每一局都会获得硬币。买到的东西从下一局开始生效。",
        "每一局都會獲得硬幣。買到的東西從下一局開始生效。",
    ),
    "Level %lld of %lld": ("等级 %lld/%lld", "等級 %lld/%lld"),
    "Buy for %lld coins": ("用 %lld 枚硬币购买", "用 %lld 枚硬幣購買"),
    "Bought": ("已购买", "已購買"),
    "Practice anything. No coins, no best.": (
        "随便练。不给硬币，也不计最高分。",
        "隨便練。不給硬幣，也不計最高分。",
    ),
    "Earlier wave": ("上一波", "上一波"),
    "Later wave": ("下一波", "下一波"),
    "Wave %lld": ("第 %lld 波", "第 %lld 波"),
    "Every sixth wave is a boss: Bitjelly on 6, the Abductor on 12, Ryūjin on 18, and Orochi on 24.": (
        "每六波有一个头目：第 6 波 Bitjelly，第 12 波诱拐者，第 18 波龙神，第 24 波大蛇。",
        "每六波有一個頭目：第 6 波 Bitjelly，第 12 波誘拐者，第 18 波龍神，第 24 波大蛇。",
    ),
    "Invincible": ("无敌", "無敵"),
    "Endless rolls": ("无限翻滚", "無限翻滾"),
    "Full power": ("满火力", "滿火力"),
    "Full power: five-way, wingmen, missiles, orbitals and three shields. Bosses arrive furious.": (
        "满火力：五向散射、僚机、导弹、环绕球和三层护盾。头目登场即暴怒。",
        "滿火力：五向散射、僚機、飛彈、環繞球和三層護盾。頭目登場即暴怒。",
    ),
    "Pick a boost": ("选一个强化", "選一個強化"),
    "Bitjelly, the Abductor, Ryūjin and Orochi all fell.": (
        "Bitjelly、诱拐者、龙神和大蛇全都倒下了。",
        "Bitjelly、誘拐者、龍神和大蛇全都倒下了。",
    ),
    "Spells captured": ("捕获的符卡", "捕獲的符卡"),
    "Grazes": ("擦弹", "擦彈"),
    "Best multiplier": ("最高倍率", "最高倍率"),
    "Finish": ("结束", "結束"),
    "Loop 2": ("第二周目", "第二周目"),
    "Loop 2!": ("第二周目！", "第二周目！"),
    "Rush cleared": ("全关通过", "全關通過"),
    "Downed by": ("击落你的是", "擊落你的是"),
    "Score %lld": ("得分 %lld", "得分 %lld"),
    "New best!": ("新纪录！", "新紀錄！"),
    "Trainer run": ("训练局", "訓練局"),
    "Share today's run": ("分享今天的成绩", "分享今天的成績"),
    "Play again": ("再来一局", "再來一局"),
    "Bitjelly": ("Bitjelly", "Bitjelly"),
    "The Abductor": ("诱拐者", "誘拐者"),
    "Ryūjin": ("龙神", "龍神"),
    "Orochi": ("大蛇", "大蛇"),
    "Lesson": ("课程", "課程"),
    "Wave": ("波次", "波次"),
    "Plating!": ("装甲！", "裝甲！"),
    "Limitations": ("局限性", "局限性"),
    # Settings → substance names in the app language, or English
    "English Substance Names": ("英文物质名称", "英文物質名稱"),
    "Show substances by their English names instead of the names used in your language. Search finds both.": (
        "以英文名称显示物质，而非你所用语言中的名称。两种名称都能搜索到。",
        "以英文名稱顯示物質，而非你所用語言中的名稱。兩種名稱都能搜尋到。",
    ),
    # Substance color system (class colors, Oklch picker, update notice)
    "Class color": ("类别颜色", "類別顏色"),
    "Custom color": ("自定义颜色", "自訂顏色"),
    "Use Class Color": ("使用类别颜色", "使用類別顏色"),
    "Lightness": ("明度", "明度"),
    "Chroma": ("彩度", "彩度"),
    "Hue": ("色相", "色相"),
    "Reset All": ("全部重置", "全部重設"),
    "Reset every substance to its class color?": (
        "将所有物质重置为类别颜色？",
        "將所有物質重設為類別顏色？",
    ),
    "Colors you picked yourself are replaced.": (
        "你自己挑选的颜色将被替换。",
        "你自己挑選的顏色將被取代。",
    ),
    "Colors now follow class": ("颜色现在跟随类别", "顏色現在跟隨類別"),
    "Every substance now gets a color from its class (stimulants share one family, psychedelics another) so a timeline reads at a glance. You can still give any substance a color of your own.": (
        "现在每种物质都会从所属类别获得颜色（兴奋剂属于一个色系，迷幻剂属于另一个），时间线一眼就能看懂。你仍然可以为任何物质自选颜色。",
        "現在每種物質都會從所屬類別獲得顏色（興奮劑屬於一個色系，迷幻劑屬於另一個），時間軸一眼就能看懂。你仍然可以為任何物質自選顏色。",
    ),
    "Use Class Colors": ("使用类别颜色", "使用類別顏色"),
    "Keep My Colors": ("保留我的颜色", "保留我的顏色"),
    # The check-in schedule section on the session screen, the sociability
    # scale, and the per-class reassurance.
    "Sociability": ("社交欲", "社交慾"),
    "Alone": ("独处", "獨處"),
    "Passed": ("已过", "已過"),
    "%lld earlier": ("更早的 %lld 条", "更早的 %lld 筆"),
    "Quiet hours": ("勿扰时段", "勿擾時段"),
    "Edit times": ("编辑时间", "編輯時間"),
    "No times on this schedule yet.": ("这份计划里还没有时间。", "這份排程裡還沒有時間。"),
    "Check-in notifications are off in Settings, so none of these will arrive.": (
        "状态确认通知在设置里是关闭的，所以这些都不会送达。",
        "狀態確認通知在設定裡是關閉的，所以這些都不會送達。",
    ),
    "Coordination can slip before you notice it, raising the risk of accidents on stairs and in the kitchen.": (
        "协调性可能在你察觉之前就已下降，增加在楼梯上和厨房里发生意外的风险。",
        "協調性可能在你察覺之前就已下降，增加在樓梯上和廚房裡發生意外的風險。",
    ),
    # Check-in lenses, the derived ladder, and the "did it work?" scale.
    "Did it work?": ("起效了吗？", "起效了嗎？"),
    "Is it working?": ("现在起效了吗？", "現在起效了嗎？"),
    "Less than usual": ("比平时弱", "比平時弱"),
    "About right": ("和平时差不多", "和平時差不多"),
    "More than usual": ("比平时强", "比平時強"),
    "Less": ("偏弱", "偏弱"),
    "One tap records how this dose is going: less than usual, about right, or more.": (
        "轻点一下即可记下这次剂量的感受：比平时弱、和平时差不多，还是比平时强。",
        "點一下即可記下這次劑量的感受：比平時弱、和平時差不多，還是比平時強。",
    ),
    "Noticing": ("正注意到", "正注意到"),
    "Any side effects?": ("有副作用吗？", "有副作用嗎？"),
    "Use these times": ("就用这些时间", "就用這些時間"),
    "Up to %lld prompts, from %lld minutes to 24 hours after the dose. The suggested times come from the modeled phases of what you logged. Each one opens a timestamped note; none of them is required.": (
        "最多 %lld 条提示，落在服用后 %lld 分钟到 24 小时之间。建议的时间来自你所记录物质的各阶段模型。每条都会打开一则带时间戳的笔记；没有一条是必须的。",
        "最多 %lld 則提示，落在服用後 %lld 分鐘到 24 小時之間。建議的時間來自你所記錄物質的各階段模型。每則都會開啟一則帶時間戳的筆記；沒有一則是必須的。",
    ),
    # Side-effect reassurance — the comedown guide's register, in one line each.
    # The felt-patterns insight.
    "Compare your rated days": (
        "比较你评过分的日子",
        "比較你評過分的日子",
    ),
    "Nothing rated yet": ("还没有打过分", "還沒有打過分"),
    "Days rated": ("已打分的天数", "已打分的天數"),
    "Not enough rated days yet. A comparison needs at least %lld rated days in each group. With fewer days, one bad week can skew the results.": (
        "评分天数还不够。一组对照需要每组至少 %lld 个评过分的日子。天数太少时，一个状态不佳的星期就可能影响结果。",
        "評分天數還不夠。一組對照需要每組至少 %lld 個評過分的日子。天數太少時，一個狀態不佳的星期就可能影響結果。",
    ),
    "These comparisons use only your own recorded days, with no control group. A difference does not establish a cause.": (
        "这些对照只使用你自己记录的日子，没有对照组。有差异不代表存在因果关系。",
        "這些對照只使用你自己記錄的日子，沒有對照組。有差異不代表存在因果關係。",
    ),
    "Both groups have similar ratings.": (
        "两组评分相近。",
        "兩組評分相近。",
    ),
    "Time of day": ("一天中的时间", "一天中的時間"),
    "Caffeine before it": ("之前的咖啡因", "之前的咖啡因"),
    "Before %@": ("%@ 之前", "%@ 之前"),
    "%@ or later": ("%@ 或更晚", "%@ 或更晚"),
    "Under %@": ("低于 %@", "低於 %@"),
    "%@ or more": ("%@ 或更多", "%@ 或更多"),
    "Weekdays": ("工作日", "工作日"),
    "Weekends": ("周末", "週末"),
    "No caffeine first": ("之前没有咖啡因", "之前沒有咖啡因"),
    "Caffeine within the hour": ("一小时内有咖啡因", "一小時內有咖啡因"),
    "Compare your dose ratings": (
        "比较你的剂量评分",
        "比較你的劑量評分",
    ),
    # Custom check-in schedule — the editor sheet, the offer banner, the menu.
    "Custom…": ("自定…", "自訂…"),
    "Pick my own times": ("自己挑选时间", "自己挑選時間"),
    "Check-in times": (
        "状态确认时间",
        "狀態確認時間",
    ),
    "No times yet. Add one below and the prompts start from your latest dose.": (
        "还没有设定时间。在下方添加一个，提示就会从你最近一次剂量开始计算。",
        "還沒有設定時間。在下方新增一個，提示就會從你最近一次劑量開始計算。",
    ),
    "%@ is already on the list.": ("%@ 已经在列表里了。", "%@ 已經在清單裡了。"),
    "You've reached the limit for check-in times in this session. Remove one to add another.": (
        "这个场次的状态确认时间已达上限。先移除一个，再添加另一个。",
        "這個場次的狀態確認時間已達上限。先移除一個，再新增另一個。",
    ),
    "The first prompt arrives at least %lld minutes after the dose.": (
        "第一条提示至少落在服用后 %lld 分钟。",
        "第一則提示至少落在服用後 %lld 分鐘。",
    ),
    "%lld m": ("%lld 分钟", "%lld 分鐘"),
    # Hormone Levels: the testosterone esters, the companion series, and the
    # calibration copy.
    "%@ %@ on %@": ("%@ %@（%@）", "%@ %@（%@）"),
    "%lld %@ injections logged. No serum curve is drawn for it: there is no validated release data.": (
        "已记录 %lld 次 %@ 注射。不为其绘制血清曲线：没有经过验证的释放数据。",
        "已記錄 %lld 次 %@ 注射。不為其繪製血清曲線：沒有經過驗證的釋放資料。",
    ),
    "About %lld to %lld %@ across the cycle": (
        "整个周期内约 %lld 至 %lld %@",
        "整個週期內約 %lld 至 %lld %@",
    ),
    "Add %@": ("添加%@", "新增%@"),
    "Aromatized estradiol": ("芳香化生成的雌二醇", "芳香化生成的雌二醇"),
    "Assumed depot levels": ("假定的储库水平", "假定的貯庫水平"),
    "Decreased": ("下降", "下降"),
    "Each ester's own release, before they sum to the serum estimate above.": (
        "每种酯各自的释放，在汇总为上方的血清估计值之前。",
        "每種酯各自的釋放，在彙總為上方的血清估計值之前。",
    ),
    "Estimated %@ level over time": ("%@ 水平随时间的估计", "%@ 水平隨時間的估計"),
    "Estimated serum estradiol": ("估计的血清雌二醇", "估計的血清雌二醇"),
    "Estimated serum estradiol or testosterone from your logged esters": (
        "根据你记录的酯估计的血清雌二醇或睾酮",
        "根據你記錄的酯估計的血清雌二醇或睪固酮",
    ),
    "Estimated serum testosterone": ("估计的血清睾酮", "估計的血清睪固酮"),
    "Hematocrit": ("血细胞比容", "血球容積比"),
    "Hemoglobin": ("血红蛋白", "血紅素"),
    "Hormone Levels": ("激素水平", "荷爾蒙濃度"),
    "Increased": ("上升", "上升"),
    "Shaded: the 300–1000 ng/dL male reference range (FDA label; Wang 2010). A reference, not a target.": (
        "阴影部分：300–1000 ng/dL 的男性参考范围（FDA 说明书；Wang 2010）。这是参考，不是目标。",
        "陰影部分：300–1000 ng/dL 的男性參考範圍（FDA 仿單；Wang 2010）。這是參考，不是目標。",
    ),
    "Testosterone (suppression)": ("睾酮（抑制）", "睪固酮（抑制）"),
    "Testosterone curves are fit from label and primary-literature half-lives; the band stays wide until your lab results calibrate it.": (
        "睾酮曲线根据说明书和原始文献中的半衰期拟合而成；在用你的化验结果校准前，误差带会较宽。",
        "睪固酮曲線根據藥品仿單和原始文獻中的半衰期擬合而成；在用你的檢驗結果校準前，誤差帶會較寬。",
    ),
    # Curve milestones, the word-state glance, the late-dose sleep clause, and
    # the adherence surfaces.
    "around %@": ("约 %@", "約 %@"),
    "Coming up": (
        "上升中",
        "上升中",
    ),
    "Wearing off": ("消退中", "消退中"),
    "%lld of %lld scheduled doses": ("%lld / %lld 次计划剂量", "%lld / %lld 次排程劑量"),
    "Which days you took your meds": ("哪些天服了药", "哪些天服了藥"),
    "Morning dose not logged": ("早间剂量未记录", "早間劑量未記錄"),
    "Evening dose not logged": ("晚间剂量未记录", "晚間劑量未記錄"),
    "Morning partly logged, evening not logged": (
        "早间部分已记录，晚间未记录",
        "早間部分已記錄，晚間未記錄",
    ),
    "Morning not logged, evening partly logged": (
        "早间未记录，晚间部分已记录",
        "早間未記錄，晚間部分已記錄",
    ),
    "Taken at %@": ("于 %@ 服用", "於 %@ 服用"),
    "Taken at": ("服用时间", "服用時間"),
    "When did you take %@?": ("你什么时候服用了 %@？", "你什麼時候服用了 %@？"),
    # SubstanceCategory.classSummary — category descriptions shown atop each
    # browse list; LocalizedStringResource literals the extractor misses, inserted
    # via NEW_KEYS and persistent because they carry a translation.
    "Act at the κ-opioid receptor rather than 5-HT2A, which is why the experience is nothing like a classical psychedelic: dysphoric, disorienting, and usually brief.": (
        "作用于 κ-阿片受体而非 5-HT2A，因此体验与经典迷幻剂截然不同：烦躁不安、方向迷失，且通常短暂。",
        "作用於 κ-鴉片受體而非 5-HT2A，因此體驗與經典迷幻劑截然不同：煩躁不安、方向迷失，且通常短暫。",
    ),
    "Block muscarinic acetylcholine receptors. Unlike psychedelics they produce true hallucinations, things that are not there and are not recognized as unreal, alongside amnesia and a narrow margin to toxicity.": (
        "阻断毒蕈碱型乙酰胆碱受体。与迷幻剂不同，它们产生真正的幻觉，即并不存在、且不被察觉为虚假的事物，并伴随健忘和狭窄的中毒安全边际。",
        "阻斷蕈毒鹼型乙醯膽鹼受體。與迷幻劑不同，它們產生真正的幻覺，即並不存在、且不被察覺為虛假的事物，並伴隨健忘和狹窄的中毒安全邊際。",
    ),
    "Positive allosteric modulators at GABA-A. They amplify the brain's own inhibitory signal rather than acting on their own. That ceiling is why they are relatively safe alone and dangerous with anything else that sedates.": (
        "GABA-A 的正向别构调节剂。它们放大大脑自身的抑制信号，而非独立起作用。这一上限使它们单独使用时相对安全，却与任何其他镇静物质同用时危险。",
        "GABA-A 的正向異位調節劑。它們放大大腦自身的抑制訊號，而非獨立起作用。這一上限使它們單獨使用時相對安全，卻與任何其他鎮靜物質同用時危險。",
    ),
    "Bind the α2δ subunit of voltage-gated calcium channels, reducing excitatory transmitter release. Not GABAergic despite the name.": (
        "结合电压门控钙通道的 α2δ 亚基，减少兴奋性递质释放。名称虽如此，但并非 GABA 能药物。",
        "結合電壓閘控鈣通道的 α2δ 次單元，減少興奮性遞質釋放。名稱雖如此，但並非 GABA 能藥物。",
    ),
    "Release serotonin, along with dopamine and noradrenaline: warmth, closeness and emotional openness rather than the perceptual change of a psychedelic. Most are amphetamines with a methylenedioxy ring.": (
        "释放血清素，以及多巴胺和去甲肾上腺素：带来温暖、亲近和情感开放，而非迷幻剂的知觉改变。多数是带有亚甲二氧基环的苯丙胺。",
        "釋放血清素，以及多巴胺和正腎上腺素：帶來溫暖、親近和情感開放，而非迷幻劑的知覺改變。多數是帶有亞甲二氧基環的安非他命。",
    ),
    "Positive allosteric modulators of the AMPA glutamate receptor. The high-impact ones carry convulsant liability; the low-impact ones are safer and weaker.": (
        "AMPA 谷氨酸受体的正向别构调节剂。作用强的有致惊厥风险；作用弱的更安全，也更弱。",
        "AMPA 麩胺酸受體的正向異位調節劑。作用強的有致驚厥風險；作用弱的更安全，也更弱。",
    ),
    "Slow central nervous system activity, mostly through GABA. Their doses add up with each other in a way that is easy to underestimate.": (
        "减缓中枢神经系统活动，主要通过 GABA。它们的剂量彼此叠加，其程度容易被低估。",
        "減緩中樞神經系統活動，主要透過 GABA。它們的劑量彼此疊加，其程度容易被低估。",
    ),
    "Block dopamine D2 receptors, and usually several serotonin receptors alongside. Sedating, and a common blunting agent for other substances.": (
        "阻断多巴胺 D2 受体，通常同时阻断数种血清素受体。具镇静作用，也是常见的钝化其他物质效果的药物。",
        "阻斷多巴胺 D2 受體，通常同時阻斷數種血清素受體。具鎮靜作用，也是常見的鈍化其他物質效果的藥物。",
    ),
    "Short chains of amino acids acting at hormone or growth-factor receptors. Almost all are injected, and almost none have long-term human data.": (
        "作用于激素或生长因子受体的短链氨基酸。几乎全为注射给药，也几乎都没有长期人体数据。",
        "作用於荷爾蒙或生長因子受體的短鏈胺基酸。幾乎全為注射給藥，也幾乎都沒有長期人體資料。",
    ),
    # Skins (Settings → Appearance)
    "Piru": ("Piru", "Piru"),
    "ely.pink": ("ely.pink", "ely.pink"),
    "Tsuki": ("Tsuki", "Tsuki"),
    "Starfield": ("星野", "星野"),
    "Jellyfish": ("水母", "水母"),
    "Graphite": ("石墨", "石墨"),
    "Linen": ("亚麻", "亞麻"),
    "Slate": ("板岩", "板岩"),
    "Paper Garden": ("纸庭", "紙庭"),
    # The skin's picker name is Aurora; the case and raw value stay `hotaru`.
    "Aurora": ("极光", "極光"),
    "Yuki": ("Yuki", "Yuki"),
    "Hebi Arcade": ("Hebi 街机", "Hebi 街機"),
    # Romanized Japanese app names stay as they are, like Tsuki / Yuki / Kumo.
    "Hanabi": ("Hanabi", "Hanabi"),
    "Kaleidoscope": ("万花筒", "萬花筒"),
    "Glyph": ("字形", "字形"),
    "Fractal": ("分形", "碎形"),
    "Halls": ("回廊", "迴廊"),
    "Detail": ("细节", "細節"),
    "Line": ("线条", "線條"),
    "Hex Color": ("十六进制颜色", "十六進位顏色"),
    "Random Seed": ("随机种子", "隨機種子"),
    "Pattern": ("图案", "圖案"),
    "Shifting Colors": ("流转色彩", "流轉色彩"),
    "Seed": ("种子", "種子"),
    "Blur": ("模糊", "模糊"),
    "Mirrors": ("镜面", "鏡面"),
    "One": ("一", "一"),
    "Four": ("四", "四"),
    "Six": ("六", "六"),
    "Speed": ("速度", "速度"),
    "Melt": ("融化", "融化"),
    "Reset Pattern": ("重置图案", "重設圖案"),
    "Selenia": ("Selenia", "Selenia"),
    # Named for what they evoke in Chinese rather than transliterated:
    # 纸醉金迷 is the idiom for lavish gilded decadence, 雷鬼 is reggae.
    "Gatsby": ("纸醉金迷", "紙醉金迷"),
    "Irie": ("雷鬼", "雷鬼"),
    "Kumo": ("Kumo", "Kumo"),
    "dose.wiki": ("dose.wiki", "dose.wiki"),
    "In partnership with dose.wiki ↗": ("与 dose.wiki 合作 ↗", "與 dose.wiki 合作 ↗"),
    "Follow System": ("跟随系统", "跟隨系統"),
    "Light Mode": ("浅色模式", "淺色模式"),
    "Dark Mode": ("深色模式", "深色模式"),
    "Decorations": ("装饰", "裝飾"),
    # Quick-log Edit sheet
    "New Drink…": ("新增饮品…", "新增飲品…"),
    "Add Favorite…": ("添加收藏…", "新增收藏…"),
    "Add Favorite": ("添加收藏", "新增收藏"),
    "Add Preset…": ("添加预设…", "新增預設…"),
    # Brand picker IR/XR grouping
    "Unbranded": ("无品牌", "無品牌"),
    "Immediate-release": ("速释", "速釋"),
    # Branded formulations section on substance detail
    "Substance default": ("物质默认", "物質預設"),
    # Injection Levels tool
    "Injection Levels": ("注射后血药水平", "注射後血中濃度"),
    "Project hormone levels from injectable esters": (
        "根据注射用酯类推算激素水平",
        "根據注射用酯類推算荷爾蒙濃度",
    ),
    "Hormone": ("激素", "荷爾蒙"),
    "Ester": ("酯类", "酯類"),
    "No specific ester": ("不指定酯类", "不指定酯類"),
    "From your log": ("来自你的记录", "來自你的記錄"),
    # Injection Levels, and strings from across the app
    "%lld mL injections converted at this strength": (
        "已按此浓度换算 %lld 次 mL 注射",
        "已按此濃度換算 %lld 次 mL 注射",
    ),
    "%lld injections are in mL. Enter the vial strength to include them.": (
        "%lld 次注射以 mL 记录。输入药瓶浓度以纳入。",
        "%lld 次注射以 mL 記錄。輸入藥瓶濃度以納入。",
    ),
    "Start from your log": ("从记录开始", "從記錄開始"),
    "Starts at today's level from your log. Next dose one interval after your last.": (
        "从记录中今天的水平开始。下一剂在上一剂后一个间隔。",
        "從記錄中今天的水平開始。下一劑在上一劑後一個間隔。",
    ),
    "Starting level": ("起始水平", "起始水平"),
    "An injected ester releases slowly from the oil depot, splits into the free hormone, and clears. The curve models that from your doses.": (
        "注射的酯从油性储库缓慢释放，分解为游离激素，再被清除。曲线据你的剂量模拟这一过程。",
        "注射的酯從油性儲庫緩慢釋放，分解為游離荷爾蒙，再被清除。曲線依你的劑量模擬這一過程。",
    ),
    "Lab calibration": ("化验校准", "化驗校準"),
    "Use my lab results": ("使用我的化验结果", "使用我的化驗結果"),
    "Height and shape fit to your results. Terminal release %@.": (
        "高度和形状已贴合你的结果。末端释放%@。",
        "高度和形狀已貼合你的結果。末端釋放%@。",
    ),
    "Height fit to your result. A second test on another day fits the shape too.": (
        "高度已贴合你的结果。另一天再测一次，形状也会贴合。",
        "高度已貼合你的結果。另一天再測一次，形狀也會貼合。",
    ),
    "Fit shape as well as height": ("同时拟合形状与高度", "同時擬合形狀與高度"),
    "%@× faster than average": (
        "快于平均（%@×）",
        "快於平均（%@×）",
    ),
    "%@× slower than average": (
        "慢于平均（%@×）",
        "慢於平均（%@×）",
    ),
    "Your own lines. Piru sets no target.": (
        "你自己的参考线。Piru 不设目标。",
        "你自己的參考線。Piru 不設目標。",
    ),
    "Older studies used radioimmunoassay, which reads higher than modern LC-MS/MS.": (
        "早期研究使用放射免疫法，其读数高于现代 LC-MS/MS。",
        "早期研究使用放射免疫法，其讀數高於現代 LC-MS/MS。",
    ),
    "Subcutaneous and intramuscular reach similar levels (196 vs 190 pg/mL head-to-head), so one curve serves both (Herndon 2023; Misakian 2025).": (
        "皮下与肌肉注射水平相近（直接对比 196 对 190 pg/mL），因此共用一条曲线（Herndon 2023；Misakian 2025）。",
        "皮下與肌肉注射濃度相近（直接對比 196 對 190 pg/mL），因此共用一條曲線（Herndon 2023；Misakian 2025）。",
    ),
    "Parameters from estrannaise.js (MIT), checked against the literature": (
        "参数来自 estrannaise.js（MIT），已对照文献核查",
        "參數來自 estrannaise.js（MIT），已對照文獻核查",
    ),
    "Enter it in your lab's unit. Stored in %@.": (
        "按化验单的单位输入。以 %@ 保存。",
        "按化驗單的單位輸入。以 %@ 儲存。",
    ),
    "fl oz": ("液量盎司", "液量盎司"),
    "Caffeine": ("咖啡因", "咖啡因"),
    "Nicotine": ("尼古丁", "尼古丁"),
    "Cannabis": ("大麻", "大麻"),
    "Ethylphenidate": ("乙苯哌酯", "乙苯哌酯"),
    "Tramadol → O-DSMT": ("曲马多 → O-DSMT", "曲馬多 → O-DSMT"),
    "Dose · %@": ("剂量 · %@", "劑量 · %@"),
    "By dose · %@": ("按剂量 · %@", "按劑量 · %@"),
    "/day": ("/天", "/天"),
    "": ("", ""),
    "—": ("—", "—"),
    "%@": (
        "%@",
        "%@",
    ),
    "“%@”": (
        "“%@”",
        "「%@」",
    ),
    "%@ · %@": ("%@ · %@", "%@ · %@"),
    "%@ mg": ("%@ mg", "%@ mg"),
    "%@–%@ %@": ("%@–%@ %@", "%@–%@ %@"),
    "%@%%": ("%@%%", "%@%%"),
    "%lld×": ("%lld×", "%lld×"),
    "DAT:SERT %@": ("DAT:SERT %@", "DAT:SERT %@"),
    "LogP": ("LogP", "LogP"),
    "SMILES": ("SMILES", "SMILES"),
    "TPSA": ("TPSA", "TPSA"),
    "mL": ("mL", "mL"),
    "%@ + %@ active together ~%lldh (%@ + %@).": (
        "%@ 与 %@ 同时活跃约 %lld 小时（%@ + %@）。",
        "%@ 與 %@ 同時活躍約 %lld 小時（%@ + %@）。",
    ),
    "%@ and %@, %@: %@": ("%@ 与 %@，%@：%@", "%@ 與 %@，%@：%@"),
    "%@ blocks the %@ that %@ needs to work.": (
        "%1$@ 会阻断 %3$@ 起效所需的 %2$@。",
        "%1$@ 會阻斷 %3$@ 起效所需的 %2$@。",
    ),
    "%@ dose rising, +%lld%% over the reporting period (%@ → %@ %@).": (
        "%@ 剂量上升，报告期内 +%lld%%（%@ → %@ %@）。",
        "%@ 劑量上升，報告期內 +%lld%%（%@ → %@ %@）。",
    ),
    "%lld reports": ("%lld 份报告", "%lld 份報告"),
    "%lld selected": ("已选 %lld 项", "已選 %lld 項"),
    "%lld%% load": ("负荷 %lld%%", "負荷 %lld%%"),
    "%lld%% remaining": ("剩余 %lld%%", "剩餘 %lld%%"),
    "≈ %@ %@ %@ at %@ kg": ("≈ %@ %@ %@（按 %@ kg）", "≈ %@ %@ %@（按 %@ kg）"),
    "About monoamine profile": ("关于单胺特征", "關於單胺特徵"),
    "Alerts": ("提醒", "提醒"),
    "Benzodiazepine effect kinetics: Vinkers & Olivier 2012; Piot & Jovanovic 2026.": (
        "苯二氮䓬效应动力学：Vinkers & Olivier 2012；Piot & Jovanovic 2026。",
        "苯二氮平效應動力學：Vinkers & Olivier 2012；Piot & Jovanovic 2026。",
    ),
    "Beta-blockers": ("β 受体阻滞剂", "β 受體阻斷劑"),
    "Beta-blockers (propranolol)": ("β 受体阻滞剂（普萘洛尔）", "β 受體阻斷劑（普萘洛爾）"),
    "Bioavailability": ("生物利用度", "生體可用率"),
    "Body content": ("体内含量", "體內含量"),
    "Body load": ("身体负荷", "身體負荷"),
    "Both active %@–%@ (%@ overlap)": (
        "两者在 %@–%@ 同时活跃（重叠 %@）",
        "兩者在 %@–%@ 同時活躍（重疊 %@）",
    ),
    "By dose": ("按剂量", "按劑量"),
    "Codeine works through CYP2D6 conversion to morphine, and most people's enzyme caps how much they make: past ~60 mg the pain relief plateaus while side effects keep climbing. Ultra-rapid metabolizers have no cap and can reach dangerous levels at ordinary doses; poor metabolizers get little relief.": (
        "可待因需经 CYP2D6 转化为吗啡才起效，多数人的酶有上限：超过约 60 mg 后镇痛不再增强，副作用却继续上升。超快代谢者没有上限，常规剂量即可达到危险水平；慢代谢者几乎没有镇痛效果。",
        "可待因需經 CYP2D6 轉化為嗎啡才起效，多數人的酶有上限：超過約 60 mg 後鎮痛不再增強，副作用卻繼續上升。超快代謝者沒有上限，常規劑量即可達到危險水平；慢代謝者幾乎沒有鎮痛效果。",
    ),
    "Combined depression peaks around %@": (
        "合并抑制作用约在 %@ 达到峰值",
        "合併抑制作用約在 %@ 達到峰值",
    ),
    "Conditioned tolerance: Siegel 1976; Siegel, Hinson, Krank & McCully 1982; Weise-Kelly & Siegel 2001; Carlton & Wolgin 1971.": (
        "条件性耐受：Siegel 1976；Siegel, Hinson, Krank & McCully 1982；Weise-Kelly & Siegel 2001；Carlton & Wolgin 1971。",
        "條件性耐受：Siegel 1976；Siegel, Hinson, Krank & McCully 1982；Weise-Kelly & Siegel 2001；Carlton & Wolgin 1971。",
    ),
    "Day": ("天", "天"),
    "Dissociatives": ("解离剂", "解離劑"),
    "Dose intensity": ("剂量强度", "劑量強度"),
    "Dosed in low milligrams. Use a milligram scale (0.001 g). Can't be measured by eye or kitchen scale.": (
        "剂量仅几毫克，请用毫克秤（0.001 g）。无法目测或用厨房秤称量。",
        "劑量僅幾毫克，請用毫克秤（0.001 g）。無法目測或用廚房秤稱量。",
    ),
    "Drug": ("药物", "藥物"),
    "Effects can outlast the duration above. %@ is still present when %@'s listed duration ends.": (
        "效应可能超过上述时长。%2$@ 的标注时长结束时，%1$@ 仍在体内。",
        "效應可能超過上述時長。%2$@ 的標註時長結束時，%1$@ 仍在體內。",
    ),
    "Emerges at %@": ("%@ 时出现", "%@ 時出現"),
    "Emotional": ("情绪", "情緒"),
    "Entries from the backup will be added to your current data. Duplicates are skipped. Automatic backups will be turned on.": (
        "备份中的记录将添加到当前数据。重复项会跳过。自动备份将开启。",
        "備份中的記錄將加入目前資料。重複項會跳過。自動備份將開啟。",
    ),
    "Estimate only": ("仅为估算", "僅為估算"),
    "First-hand reports. Opens in your browser.": (
        "第一手报告。在浏览器中打开。",
        "第一手報告。在瀏覽器中開啟。",
    ),
    "For most substances, twice the dose is roughly twice the exposure. For these, an enzyme or carrier runs out of capacity: exposure climbs faster than the dose, or an effect stops climbing. Estimates only.": (
        "多数物质剂量加倍，暴露量也大致加倍。而这些物质的酶或转运体会饱和：暴露量的增长快于剂量，或效应不再增强。仅为估算。",
        "多數物質劑量加倍，暴露量也大致加倍。而這些物質的酶或轉運體會飽和：暴露量的增長快於劑量，或效應不再增強。僅為估算。",
    ),
    "GHB's clearing pathway saturates at moderate recreational doses: 25 → 35 mg/kg gave ~40% more exposure, and doubling the regulated product's dose raises exposure ~3.8×. Other depressants, especially alcohol, compound it. No reliable human Km/Vmax exists, so there is no curve.": (
        "GHB 的清除通路在中等娱乐剂量下即饱和：25 → 35 mg/kg 使暴露量增加约 40%，处方制剂剂量加倍则暴露量增至约 3.8 倍。其他中枢抑制药（尤其是酒精）会加重这一效应。目前没有可靠的人体 Km/Vmax 数据，因此没有曲线。",
        "GHB 的清除通路在中等娛樂劑量下即飽和：25 → 35 mg/kg 使暴露量增加約 40%，處方製劑劑量加倍則暴露量增至約 3.8 倍。其他中樞抑制藥（尤其是酒精）會加重這一效應。目前沒有可靠的人體 Km/Vmax 資料，因此沒有曲線。",
    ),
    "How much of a dose becomes its active form is partly genetic. The same dose can produce noticeably more effect in some people than in others.": (
        "一剂中有多少转化为活性形式部分取决于基因。同样的剂量在某些人身上效应明显更强。",
        "一劑中有多少轉化為活性形式部分取決於基因。同樣的劑量在某些人身上效應明顯更強。",
    ),
    "Injection": ("注射", "注射"),
    "Intensity spectrum": ("强度谱", "強度譜"),
    "Keep Order": ("保持顺序", "保持順序"),
    "Load": ("负荷", "負荷"),
    "Low Stock": ("库存不足", "庫存不足"),
    "Measure": ("测量", "測量"),
    "Merge Backup": ("合并备份", "合併備份"),
    "Mild": ("轻微", "輕微"),
    "Model a fixed dose schedule's plateau": (
        "模拟固定给药方案的平台期",
        "模擬固定給藥方案的平台期",
    ),
    "Notifications are turned off in Settings. Alerts below can't be delivered until they're allowed again.": (
        "通知已在“设置”中关闭。重新允许前，以下提醒无法送达。",
        "通知已在「設定」中關閉。重新允許前，以下提醒無法送達。",
    ),
    "On a fixed schedule doses overlap and the level climbs until intake and clearance balance: steady state.": (
        "固定方案下各剂量相互重叠，水平持续上升，直到摄入与清除平衡：稳态。",
        "固定方案下各劑量相互重疊，水平持續上升，直到攝入與清除平衡：穩態。",
    ),
    "Overdose": ("过量", "過量"),
    "Peak opioid load %lld MME/day, above the CDC 90 MME reference.": (
        "阿片负荷峰值 %lld MME/天，高于 CDC 90 MME 参考值。",
        "鴉片類負荷峰值 %lld MME/天，高於 CDC 90 MME 參考值。",
    ),
    "Peak opioid load %lld MME/day, at or above the CDC 50 MME reference.": (
        "阿片负荷峰值 %lld MME/天，达到或高于 CDC 50 MME 参考值。",
        "鴉片類負荷峰值 %lld MME/天，達到或高於 CDC 50 MME 參考值。",
    ),
    "Phenotype": ("表型", "表型"),
    "Population-average half-lives in a one-compartment model.": (
        "单室模型中的群体平均半衰期。",
        "單室模型中的群體平均半衰期。",
    ),
    "Projected Steady State": ("预计稳态", "預計穩態"),
    "Psychedelics": (
        "迷幻剂",
        "迷幻劑",
    ),
    "Range": ("范围", "範圍"),
    "Reduced effect (~%@)": ("效应减弱（约 %@）", "效應減弱（約 %@）"),
    "Reference high": ("参考上限", "參考上限"),
    "Reference low": ("参考下限", "參考下限"),
    "Remove Backup?": ("删除备份？", "刪除備份？"),
    "Remove Existing Backup": ("删除已有备份", "刪除已有備份"),
    "Save it as a screenshot, a PDF report, or a Markdown summary.": (
        "保存为截图、PDF 报告或 Markdown 摘要。",
        "儲存為截圖、PDF 報告或 Markdown 摘要。",
    ),
    "Sedatives": ("镇静剂", "鎮靜劑"),
    "Serotonin releasers": ("血清素释放剂", "血清素釋放劑"),
    "Share Substance": ("分享物质", "分享物質"),
    "Share this session": (
        "分享本场",
        "分享本場",
    ),
    "Social": ("社交", "社交"),
    "Substance Info": ("物质信息", "物質資訊"),
    "Swipe up or down to change the dose": ("上下滑动调整剂量", "上下滑動調整劑量"),
    "Tap to view": ("轻点查看", "點一下查看"),
    "The intestinal carrier (system-L / LAT1) saturates, so the fraction absorbed falls from ~60% at 900 mg/day to ~27% at 4800 mg/day.": (
        "肠道转运体（system-L / LAT1）会饱和，吸收比例从 900 mg/天时的约 60% 降至 4800 mg/天时的约 27%。",
        "腸道轉運體（system-L / LAT1）會飽和，吸收比例從 900 mg/天時的約 60% 降至 4800 mg/天時的約 27%。",
    ),
    "Tramadol becomes a strong opioid only after CYP2D6 converts it to O-DSMT, so the ceiling depends on your genes: most people plateau, ultra-rapid metabolizers don't. Repeated dosing raises tramadol's own absorption (~75% → 90–100%), and CYP2D6 inhibitors (paroxetine, fluoxetine, bupropion) mute the opioid effect while leaving the parent's serotonergic and seizure risk.": (
        "曲马多只有经 CYP2D6 转化为 O-DSMT 后才成为强效阿片类药物，因此上限取决于基因：多数人会达到平台期，超快代谢者则不会。重复给药会提高曲马多自身的吸收（约 75% → 90–100%），而 CYP2D6 抑制剂（帕罗西汀、氟西汀、安非他酮）会减弱阿片类效应，但母体的血清素能和癫痫风险不变。",
        "曲馬多只有經 CYP2D6 轉化為 O-DSMT 後才成為強效鴉片類，因此上限取決於基因：多數人會達到平台期，超快代謝者則不會。重複給藥會提高曲馬多自身的吸收（約 75% → 90–100%），而 CYP2D6 抑制劑（帕羅西汀、氟西汀、安非他酮）會減弱鴉片效應，但母體的血清素能和癲癇風險不變。",
    ),
    "Trends, exposure, and overlap": ("趋势、暴露量与重叠", "趨勢、暴露量與重疊"),
    "Units you defined for your doses": ("你为剂量定义的单位", "你為劑量定義的單位"),
    "Used %lld of %lld days (%lld%%).": (
        "%2$lld 天中使用了 %1$lld 天（%3$lld%%）。",
        "%2$lld 天中使用了 %1$lld 天（%3$lld%%）。",
    ),
    "Used %lld of %lld days; longest break %lld days.": (
        "%2$lld 天中使用了 %1$lld 天；最长间断 %3$lld 天。",
        "%2$lld 天中使用了 %1$lld 天；最長間斷 %3$lld 天。",
    ),
    "View substance card": ("查看物质卡片", "查看物質卡片"),
    "Yesterday's %@ weren't logged": ("昨天的 %@ 未记录", "昨天的 %@ 未記錄"),
    "α₂-agonists": ("α₂ 激动剂", "α₂ 促效劑"),
    "α₂-agonists (clonidine)": ("α₂ 激动剂（可乐定）", "α₂ 促效劑（可樂定）"),
    "Vial concentration": ("药瓶浓度", "藥瓶濃度"),
    "Manual schedule": ("手动方案", "手動方案"),
    "%lld injections from your log": ("来自你记录的 %lld 次注射", "來自你記錄的 %lld 次注射"),
    "Every": ("每", "每"),
    "Estimated %@ level": ("预计%@水平", "預計%@水平"),
    "Estimated level over time": (
        "估算水平随时间的变化",
        "估算水平隨時間的變化",
    ),
    "Ranges from about %lld to %lld %@ across the cycle": (
        "整个周期内约在 %lld 到 %lld %@ 之间",
        "整個週期內約在 %lld 到 %lld %@ 之間",
    ),
    "Estimated trough": ("预计谷值", "預計谷值"),
    "Estimated peak": ("预计峰值", "預計峰值"),
    "Time in range": ("在范围内的时间", "在範圍內的時間"),
    "of the cycle, between your lines": (
        "周期内，位于两条参考线之间",
        "週期內，位於兩條參考線之間",
    ),
    "Estradiol": ("雌二醇", "雌二醇"),
    "Testosterone": (
        "睾酮",
        "睪固酮",
    ),
    "Uncalibrated": ("未校准", "未校準"),
    "1 result": ("1 项结果", "1 項結果"),
    "Calibrated · %lld results": ("已校准 · %lld 项结果", "已校準 · %lld 項結果"),
    "Add lab result": ("添加化验结果", "加入化驗結果"),
    "Reference lines": ("参考线", "參考線"),
    "Low line": ("下参考线", "下參考線"),
    "High line": ("上参考线", "上參考線"),
    "More on injectable estradiol dosing (diyhrt.info)": (
        "更多注射用雌二醇剂量信息（diyhrt.info）",
        "更多注射用雌二醇劑量資訊（diyhrt.info）",
    ),
    "Personal calibration": ("个人校准", "個人校準"),
    "Enter the concentration. A volume alone isn't a dose.": (
        "请输入浓度。仅有体积并不构成剂量。",
        "請輸入濃度。僅有體積並不構成劑量。",
    ),
    "1M": ("1个月", "1個月"),
    "3M": ("3个月", "3個月"),
    "6M": ("6个月", "6個月"),
    "Edit concentrations…": ("编辑浓度…", "編輯濃度…"),
    "Concentrations": ("浓度", "濃度"),
    "New concentration": ("新建浓度", "新增濃度"),
    "Edit concentration": ("编辑浓度", "編輯濃度"),
    "Concentration emoji": ("浓度表情符号", "濃度表情符號"),
    "Name (e.g. EV 40)": ("名称（例如 EV 40）", "名稱（例如 EV 40）"),
    "Draw date": ("采血日期", "採血日期"),
    "Serum level": (
        "血清水平",
        "血清濃度",
    ),
    "Included in calibration": ("已纳入校准", "已納入校準"),
    "Excluded from calibration": ("已排除于校准", "已排除於校準"),
    # Timeline options menu
    "Compress Empty Time": ("压缩空闲时间", "壓縮空閒時間"),
    "Curves": ("曲线", "曲線"),
    # Timeline curve scale
    "Curve Scale": ("曲线比例", "曲線比例"),
    "Dose Strength": ("剂量强度", "劑量強度"),
    "Largest Dose, 7 Days": ("7 天内最大剂量", "7 天內最大劑量"),
    "Largest Dose, 30 Days": ("30 天内最大剂量", "30 天內最大劑量"),
    "Largest Dose, 90 Days": ("90 天内最大剂量", "90 天內最大劑量"),
    "Largest Dose Ever": ("历来最大剂量", "歷來最大劑量"),
    # Session notes
    "Notes at their T+ offsets, descriptors by domain. 1 session with notes": (
        "按 T+ 偏移列出的笔记，按领域分组的描述词。1 个场次有笔记",
        "按 T+ 偏移列出的筆記，按領域分組的描述詞。1 個場次有筆記",
    ),
    "Notes at their T+ offsets, descriptors by domain. %lld sessions with notes": (
        "按 T+ 偏移列出的笔记，按领域分组的描述词。%lld 个场次有笔记",
        "按 T+ 偏移列出的筆記，按領域分組的描述詞。%lld 個場次有筆記",
    ),
    "Notes at their T+ offsets, descriptors by domain. None of the selected sessions has notes yet": (
        "按 T+ 偏移列出的笔记，按领域分组的描述词。所选场次还没有笔记",
        "按 T+ 偏移列出的筆記，按領域分組的描述詞。所選場次還沒有筆記",
    ),
    # Library "Yours" card
    "Yours": ("你的", "你的"),
    "Star a substance to keep it here": ("给物质加星即可收藏在此", "為物質加星即可收藏於此"),
    "Substances you added or customized": ("你添加或自定义的物质", "你新增或自訂的物質"),
    # Check-ins, session notes, the Shulgin scale, the effect glossary, dock labels
    "Check In on Every Session": ("每个场次都确认状态", "每個場次都確認狀態"),
    "%lld notes": ("%lld 条笔记", "%lld 則筆記"),
    "1 note": ("1 条笔记", "1 則筆記"),
    "A rare, transcendental peak state: serene, all-encompassing, and outside the ordinary scale.": (
        "罕见的超越性巅峰状态：宁静、包容一切，超出常规量表。",
        "罕見的超越性巔峰狀態：寧靜、包容一切，超出常規量表。",
    ),
    "About the Shulgin scale": ("关于舒尔金量表", "關於舒爾金量表"),
    "Add Summary": ("添加总结", "新增總結"),
    "Check-in": (
        "状态确认",
        "狀態確認",
    ),
    "Check-ins": (
        "状态确认提醒",
        "狀態確認提醒",
    ),
    "Collapses the group": ("收起分组", "收起分組"),
    "Definite, but the nature or duration not yet clear; ordinary activity possible.": (
        "确定有效应，但性质或持续时间尚不清楚；可进行日常活动。",
        "確定有效應，但性質或持續時間尚不清楚；可進行日常活動。",
    ),
    "Delete this note?": ("删除这条笔记？", "刪除這則筆記？"),
    "Descriptors": ("描述词", "描述詞"),
    "Edit Summary": ("编辑总结", "編輯總結"),
    "Every hour": ("每小时", "每小時"),
    "Expands the group": ("展开分组", "展開分組"),
    "How is it going?": ("现在感觉如何？", "現在感覺如何？"),
    "How was it, overall?": ("整体感觉如何？", "整體感覺如何？"),
    "Mood": ("心情", "心情"),
    "Not recorded": ("未记录", "未記錄"),
    "Removes the descriptor": ("移除描述词", "移除描述詞"),
    "Search effects": ("搜索效应", "搜尋效應"),
    "Matches “%@”": ("匹配“%@”", "符合「%@」"),
    "Effect Glossary": ("效应词汇表", "效應詞彙表"),
    "What each effect means, grouped by kind": (
        "每种效应的含义，按类别分组",
        "每種效應的含義，按類別分組",
    ),
    'Shulgin & Shulgin, PiHKAL: A Chemical Love Story (1991), "The Shulgin Rating Scale".': (
        "Shulgin & Shulgin，《PiHKAL: A Chemical Love Story》(1991)，“The Shulgin Rating Scale”。",
        "Shulgin & Shulgin，《PiHKAL: A Chemical Love Story》(1991)，「The Shulgin Rating Scale」。",
    ),
    "Stimulated": ("兴奋", "興奮"),
    "The Apple Health sample nearest this time.": (
        "最接近此时间的 Apple 健康样本。",
        "最接近此時間的 Apple 健康樣本。",
    ),
    "The Shulgin Rating Scale": ("舒尔金评级量表", "舒爾金評級量表"),
    "Threshold: a real effect, its nature not yet clear.": (
        "阈值：真实的效应，性质尚不清楚。",
        "閾值：真實的效應，性質尚不清楚。",
    ),
    "Trip Report": (
        "体验报告",
        "體驗報告",
    ),
    "What do you notice?": ("你注意到了什么？", "你注意到了什麼？"),
    "%@ due": ("%@ 待服", "%@ 待服"),
    "%@ is": ("%@ 是", "%@ 是"),
    "%@ since %@": ("距%2$@ %1$@", "距%2$@ %1$@"),
    "Add Label": ("添加标签", "新增標籤"),
    "Add Label…": ("添加标签…", "新增標籤…"),
    "Add Shortcut": ("添加快捷方式", "新增捷徑"),
    "Add Shortcut…": ("添加快捷方式…", "新增捷徑…"),
    "Dock Label": ("底栏标签", "底欄標籤"),
    "Dock Shortcuts": ("底栏快捷方式", "底欄捷徑"),
    "Edit Label": ("编辑标签", "編輯標籤"),
    "Kind": ("类型", "類型"),
    "Meds Due": ("待服药物", "待服藥物"),
    "Next: %@ in %@": ("下次：%@，%@ 后", "下次：%@，%@ 後"),
    "Opens Log with that substance and its usual dose filled in. Tap Log to record it.": (
        "打开“记录”并填入该物质及其常用剂量。轻点“记录”才会保存。",
        "開啟「記錄」並填入該物質及其常用劑量。點一下「記錄」才會儲存。",
    ),
    "Shown while the time is inside this range. A range ending before it starts wraps past midnight.": (
        "在此时间范围内显示；结束早于开始则跨越午夜。",
        "在此時間範圍內顯示；結束早於開始則跨越午夜。",
    ),
    "Shows “2 due”, or the med’s name when exactly one is due. Otherwise, shows the next applicable label.": (
        "显示“2 项待服”，仅一种用药待服时显示药名；否则显示下一个适用的标签。",
        "顯示「2 項待服」，僅一種用藥待服時顯示藥名；否則顯示下一個適用的標籤。",
    ),
    "Since last dose": ("距上次剂量", "距上次劑量"),
    "Text": ("文本", "文字"),
    "Timed Text": ("定时文本", "定時文字"),
    "Timer": ("计时", "計時"),
    "Until": ("到", "到"),
    "Until next med": ("距下次用药", "距下次用藥"),
    "Up to %lld characters.": ("最多 %lld 个字符。", "最多 %lld 個字元。"),
    "Up to three, shown at the left of the dock.": (
        "最多三个，显示在底栏左侧。",
        "最多三個，顯示在底欄左側。",
    ),
    "Tabs": ("标签页", "分頁"),
    "In the Tab Bar": ("标签栏中", "分頁列中"),
    "Add a Tab…": ("添加标签页…", "新增分頁…"),
    # Settings ▸ Tabs: renaming a tab
    "Rename Tab": ("重命名标签页", "重新命名分頁"),
    "Tab name": ("标签页名称", "分頁名稱"),
    "Use Original Name": ("使用原名", "使用原始名稱"),
    "Leave it empty to use the original name.": ("留空即使用原名。", "留空即使用原始名稱。"),
    "The tab bar is full. Remove a tab to add another.": (
        "标签栏已满。移除一个标签页后才能添加。",
        "分頁列已滿。移除一個分頁後才能新增。",
    ),
    "At least one tab besides Search stays in the bar.": (
        "除搜索外，标签栏至少保留一个标签页。",
        "除搜尋外，分頁列至少保留一個分頁。",
    ),
    "Screens": ("页面", "頁面"),
    "“2 due”, or the med’s name when one is due": (
        "“2 项待服”，或仅一项时的药名",
        "「2 項待服」，或僅一項時的藥名",
    ),
    "%@ is due": ("%@ 该服用了", "%@ 該服用了"),
    "%@ · %lld days left": ("%@ · 剩余 %lld 天", "%@ · 剩餘 %lld 天"),
    "Add Title…": ("添加标题…", "新增標題…"),
    "By Category": ("按类别", "按類別"),
    "By Substance": ("按物质", "按物質"),
    "Grouped": ("分组", "分組"),
    "Hides this notice": ("隐藏此提示", "隱藏此提示"),
    "Next: %@ at %@": ("下一次：%@，%@", "下一次：%@，%@"),
    "Opens the restock form": ("打开补货表单", "開啟補貨表單"),
    "Rename…": ("重命名…", "重新命名…"),
    "Share Report": ("分享报告", "分享報告"),
    "Yesterday's %@ wasn't logged": ("昨天的%@未记录", "昨天的%@未記錄"),
    "Yesterday's afternoon dose of %@ wasn't logged": (
        "昨天下午的%@剂量未记录",
        "昨天下午的%@劑量未記錄",
    ),
    "Yesterday's evening dose of %@ wasn't logged": (
        "昨天晚上的%@剂量未记录",
        "昨天晚上的%@劑量未記錄",
    ),
    "Yesterday's morning dose of %@ wasn't logged": (
        "昨天早上的%@剂量未记录",
        "昨天早上的%@劑量未記錄",
    ),
    "Yesterday's night dose of %@ wasn't logged": (
        "昨天夜间的%@剂量未记录",
        "昨天夜間的%@劑量未記錄",
    ),
    "Compact Entries": ("紧凑记录", "精簡記錄"),
    "Show Timeline Axis": ("显示时间轴", "顯示時間軸"),
    "%@ mL": ("%@ 毫升", "%@ 毫升"),
    "%@ pieces": ("%@ 件", "%@ 件"),
    "%lld lines read": ("已读取 %lld 行", "已讀取 %lld 行"),
    "Add to Inventory": ("加入库存", "加入庫存"),
    "Barcode": ("条码", "條碼"),
    "Barcode read · %@": ("已读取条码 · %@", "已讀取條碼 · %@"),
    "Barcode recognized · %@": ("已识别条码 · %@", "已識別條碼 · %@"),
    "Brand": ("品牌", "品牌"),
    "Capsule": ("胶囊", "膠囊"),
    "Identify": ("识别", "識別"),
    "Liquid": ("液体", "液體"),
    "Not in the library": (
        "不在物质库中",
        "不在物質庫中",
    ),
    "No match in Piru's database, and no medication name could be read clearly enough to search.": (
        "Piru 的数据库中没有匹配项，也未能清楚识别出可用于搜索的药品名称。",
        "Piru 的資料庫中沒有符合項目，也未能清楚辨識出可用於搜尋的藥品名稱。",
    ),
    "No match in Piru's database. Look up “%@” elsewhere:": (
        "Piru 的数据库中没有匹配项。到其他来源查找“%@”：",
        "Piru 的資料庫中沒有符合項目。到其他來源查詢「%@」：",
    ),
    "Couldn't read any text clearly.": (
        "未能清楚识别任何文字。",
        "未能清楚辨識任何文字。",
    ),
    "Pack size": ("包装规格", "包裝規格"),
    "Pieces": ("件", "件"),
    "Point at the box: name, strength, barcode": (
        "对准药盒：名称、规格、条码",
        "對準藥盒：名稱、規格、條碼",
    ),
    "Scan Another": ("再扫一个", "再掃一個"),
    "Scan a box": ("扫描药盒", "掃描藥盒"),
    "Scanning isn't available on this device.": ("此设备不支持扫描。", "此裝置不支援掃描。"),
    "Search PubChem": ("搜索 PubChem", "搜尋 PubChem"),
    "Search Wikipedia": ("搜索维基百科", "搜尋維基百科"),
    "Tablet": ("片剂", "錠劑"),
    "confident": ("确定", "確定"),
    "probable": ("可能", "可能"),
    "unrecognized": ("未识别", "未識別"),
    # Settings hints, daily progress, colors, plot labels
    "· %lld of %lld": ("· 已服 %1$lld / %2$lld", "· 已服 %1$lld / %2$lld"),
    "%lld of %lld logged today": ("今天已记录 %1$lld / %2$lld", "今天已記錄 %1$lld / %2$lld"),
    "Colors": ("颜色", "顏色"),
    "A color for every substance you log": (
        "为你记录的每种物质配一个颜色",
        "為你記錄的每種物質配一個顏色",
    ),
    "Name on plot": ("在图上显示名称", "在圖上顯示名稱"),
    "%@, this substance": ("%@，当前物质", "%@，目前物質"),
    "%@, measured in the same study": ("%@，同一研究中测得", "%@，同一研究中測得"),
    # Unified timeline (Journal → Active Now / Timeline grouping)
    "No Entries Yet": (
        "还没有记录",
        "還沒有記錄",
    ),
    "Projected · %@": (
        "预测 · %@",
        "預測 · %@",
    ),
    "Effect curves": (
        "效应曲线",
        "效應曲線",
    ),
    "Body load (PK)": (
        "体内负荷（药代）",
        "體內負荷（藥動）",
    ),
    "Display Options": (
        "显示选项",
        "顯示選項",
    ),
    "Previous Year": (
        "上一年",
        "上一年",
    ),
    "Next Year": (
        "下一年",
        "下一年",
    ),
    # The methamphetamine class-mechanism description.
    # The opioid converter's picker label for transdermal fentanyl: fentanyl shares
    # one substance row across every route, so the route is what disambiguates it.
    "%@ (transdermal)": (
        "%@（透皮贴）",
        "%@（經皮貼片）",
    ),
    # Why the converter will not convert methadone. CDC 2022 does publish a single
    # factor (4.7) for population-level accounting; Piru declines to use it, so the
    # copy states Piru's choice rather than a claim about CDC.
    # Why transdermal fentanyl cannot share the mg-based table.
    # Why buprenorphine is excluded from MME entirely.
    # The signaling cascade's own label in the pharmacology card, so it does
    # not read as a second mechanism description.
    "Downstream": ("下游", "下游"),
    # Shown in place of "Fully eliminated" when no half-life is known, so an
    # unmodelable dose is not reported as gone.
    "No half-life data": (
        "无半衰期数据",
        "無半衰期資料",
    ),
    # Contraindication flag labels — Piru's own wording for a normalized
    # label contraindication (see Piru/Domain/ContraindicationFlag.swift).
    "Urinary retention": ("尿潴留", "尿滯留"),
    "Patterns": ("规律", "規律"),
    "Days used, exposure, dose trend, and overlap": (
        "用药天数、暴露、剂量趋势与重叠",
        "用藥天數、暴露、劑量趨勢與重疊",
    ),
    # Reports & Export hub (Insights → Reports)
    "Reports": ("报告", "報告"),
    "Latest": ("最近", "最近"),
    "By Date": ("按日期", "按日期"),
    "Select sessions": (
        "选择场次",
        "選擇場次",
    ),
    "Select Sessions": (
        "选择场次",
        "選擇場次",
    ),
    "%lld of %lld sessions": (
        "%lld / %lld 个场次",
        "%lld / %lld 個場次",
    ),
    "Session Images": (
        "场次图片",
        "場次圖片",
    ),
    "Stitched Image": ("拼接图片", "拼接圖片"),
    "All selected sessions in one tall image": (
        "所有选中的场次合成为一张长图",
        "所有選取的場次合成為一張長圖",
    ),
    "Plain-text session data, for notes, AI, or records": (
        "纯文本场次数据，用于笔记、AI 或存档",
        "純文字場次資料，用於筆記、AI 或存檔",
    ),
    "· %lld entries": ("· %lld 条记录", "· %lld 筆記錄"),
    "%lld sessions as individual images": (
        "%lld 个场次导出为单独图片",
        "%lld 個場次匯出為單獨圖片",
    ),
    "Sessions in this range as individual images": (
        "此范围内的场次导出为单独图片",
        "此範圍內的場次匯出為單獨圖片",
    ),
    "Nothing to Summarize": ("暂无可汇总内容", "暫無可彙總內容"),
    "Nothing logged in this range.": ("此范围内没有记录。", "此範圍內沒有記錄。"),
    "Days used": ("用药天数", "用藥天數"),
    "of %lld days": ("共 %lld 天", "共 %lld 天"),
    "of days": ("天数占比", "天數占比"),
    "longest break": ("最长间断", "最長間斷"),
    "since last": ("距上次", "距上次"),
    "Cumulative exposure": ("累积暴露", "累積暴露"),
    "Opioids: peak day ≈ %@ MME": ("阿片类：单日峰值 ≈ %@ MME", "鴉片類：單日峰值 ≈ %@ MME"),
    "Average %@ MME/day over the range": ("此范围内平均 %@ MME/天", "此範圍內平均 %@ MME/天"),
    "%@: %@ %@ total": ("%@：共 %@ %@", "%@：共 %@ %@"),
    "Dose trend": ("剂量趋势", "劑量趨勢"),
    "steady": ("平稳", "平穩"),
    "rising": ("上升", "上升"),
    "falling": ("下降", "下降"),
    "%@: dose %@, %@": ("%@：剂量%@，%@", "%@：劑量%@，%@"),
    "Active together": ("同时活跃", "同時活躍"),
    "%@ and %@: %@ active together": ("%@ 与 %@：同时活跃 %@", "%@ 與 %@：同時活躍 %@"),
    "MME": ("MME", "MME"),
    "mg diazepam-eq": ("mg 地西泮当量", "mg 地西泮當量"),
    "common doses": ("中等剂量", "中等劑量"),
    "Nothing to Model": ("暂无可建模数据", "暫無可建模資料"),
    "None of the chosen substances have a modeled curve in this range": (
        "所选物质在此范围内都没有可建模的曲线",
        "所選物質在此範圍內都沒有可建模的曲線",
    ),
    "None of your logged substances in this range have a modeled elimination curve.": (
        "此范围内记录的物质都没有可建模的消除曲线。",
        "此範圍內記錄的物質都沒有可建模的消除曲線。",
    ),
    "Nothing in your body at this time": ("此刻体内没有留存", "此刻體內沒有留存"),
    "When and how much you log": ("你在何时、记录了多少", "你在何時、記錄了多少"),
    "Receptor Load": ("受体负荷", "受體負荷"),
    "Toggles this mechanism's line": ("切换该机制的曲线", "切換該機制的曲線"),
    "Steady state": ("稳态", "穩態"),
    "Plateau": ("平台", "平台"),
    "Buildup": ("累积", "累積"),
    "Reaches": ("达到", "達到"),
    "Between doses": ("两次用药之间", "兩次用藥之間"),
    "about daily": ("约每天", "約每天"),
    "about every 2 days": ("约每2天", "約每2天"),
    "<1 day": ("不到1天", "不到1天"),
    "clears, no buildup": ("清除，无累积", "清除，無累積"),
    "every ~%lld h": ("约每 %lld 小时", "約每 %lld 小時"),
    "every ~%@ days": ("约每 %@ 天", "約每 %@ 天"),
    "Accumulation curve for %@": ("%@ 的累积曲线", "%@ 的累積曲線"),
    "Plateaus around %@, %@× one dose, reached in %@": (
        "稳定在约 %@，为单次剂量的 %@ 倍，在 %@ 内达到",
        "穩定在約 %@，為單次劑量的 %@ 倍，在 %@ 內達到",
    ),
    "Clears between doses; each peaks around %@": (
        "两次用药之间清除；每次峰值约 %@",
        "兩次用藥之間清除；每次峰值約 %@",
    ),
    "%@ now at %@ %@": ("%@ 现为 %@ %@", "%@ 現為 %@ %@"),
    "%@ now at %@": ("%@ 现为 %@", "%@ 現為 %@"),
    # ---- Steady State tool ----
    "Steady State": ("稳态", "穩態"),
    "Where a repeated dose settles, and when": (
        "重复用药最终稳定在何处，以及需要多久",
        "重複用藥最終穩定在何處，以及需要多久",
    ),
    "Every 4 hours": ("每 4 小时", "每 4 小時"),
    "Every 6 hours": ("每 6 小时", "每 6 小時"),
    "Every 8 hours": ("每 8 小时", "每 8 小時"),
    "Every 12 hours": ("每 12 小时", "每 12 小時"),
    "Once daily": ("每天一次", "每天一次"),
    "Twice daily": ("每天两次", "每天兩次"),
    "Steady state by": ("达到稳态", "達到穩態"),
    "Accumulation": ("蓄积", "蓄積"),
    "Plateau range": ("平台范围", "平台範圍"),
    "%@ · trough to peak": ("%@ · 谷值到峰值", "%@ · 谷值到峰值"),
    "Fluctuation": ("波动", "波動"),
    "smooth": ("平稳", "平穩"),
    "days": ("天", "天"),
    "Climbs from one dose to a steady-state range of %@ to %@ %@, reached in about %lld days": (
        "从单次剂量上升到 %@ 到 %@ %@ 的稳态范围，约 %lld 天达到",
        "從單次劑量上升到 %@ 到 %@ %@ 的穩態範圍，約 %lld 天達到",
    ),
    # ---- Benzo effect ladder + occupancy / withdrawal ----
    "%lld days": ("%lld 天", "%lld 天"),
    "Muscle relaxation": ("肌肉松弛", "肌肉鬆弛"),
    "Coordination": ("协调", "協調"),
    "GABA-A receptor load over time": (
        "随时间变化的 GABA-A 受体负荷",
        "隨時間變化的 GABA-A 受體負荷",
    ),
    "Some effects fade, others don't": ("有些效应会减弱，有些不会", "有些效應會減弱，有些不會"),
    "Why these effects differ": ("这些效应为何不同", "這些效應為何不同"),
    # ---- Cannabis presets (Quick Log) ----
    "Standard joint": ("标准大麻卷", "標準大麻捲"),
    "Standard THC unit": ("标准 THC 单位", "標準 THC 單位"),
    "Edit Presets…": ("编辑预设…", "編輯預設…"),
    "Edit Preset": ("编辑预设", "編輯預設"),
    "Preset name (e.g. cart session)": ("预设名称（如烟弹一次）", "預設名稱（如煙彈一次）"),
    "There’s already a preset named “%@”.": ("已有名为“%@”的预设。", "已有名為「%@」的預設。"),
    "Amounts are milligrams of THC, not the weight of the flower.": (
        "用量为 THC 的毫克数，而非花的重量。",
        "用量為 THC 的毫克數，而非花的重量。",
    ),
    "A standard joint is 7 mg, close to the median THC measured in joints people donated in Barcelona. A standard THC unit is 5 mg, a unit proposed for every product and way of taking it.": (
        "标准大麻卷为 7 mg，接近巴塞罗那民众捐赠的大麻卷中测得的 THC 中位数。标准 THC 单位为 5 mg，是为所有产品和使用方式提出的单位。",
        "標準大麻捲為 7 mg，接近巴塞隆納民眾捐贈的大麻捲中測得的 THC 中位數。標準 THC 單位為 5 mg，是為所有產品與使用方式提出的單位。",
    ),
    "Built In": ("内置", "內建"),
    "Preset: %@": ("预设：%@", "預設：%@"),
    "Choose preset": ("选择预设", "選擇預設"),
    "Opens your presets": ("打开你的预设", "打開你的預設"),
    # ---- Custom units (Settings) ----
    "Custom Units": ("自定义单位", "自訂單位"),
    "No Custom Units": ("暂无自定义单位", "尚無自訂單位"),
    "Add Custom Unit": ("添加自定义单位", "新增自訂單位"),
    "Edit Custom Unit": ("编辑自定义单位", "編輯自訂單位"),
    "unit": ("单位", "單位"),
    "1 %@ =": ("1 %@ =", "1 %@ ="),
    "Unit label (e.g. capsule)": ("单位名称（如胶囊）", "單位名稱（如膠囊）"),
    'This substance already has a "%@" unit.': (
        "该物质已有“%@”单位。",
        "此物質已有「%@」單位。",
    ),
    "Logs in this unit convert to the mass automatically.": (
        "以该单位记录时会自动换算为质量。",
        "以此單位記錄時會自動換算為質量。",
    ),
    # ---- Approximate dose flag ----
    "Approximate amount": ("近似用量", "近似用量"),
    "Unknown amount": ("用量未知", "用量未知"),
    "unknown amount": ("用量未知", "用量未知"),
    "Logs the dose with no number; it stays out of curves, totals, and tolerance.": (
        "不记录数值；这条记录不会计入曲线、总量和耐受性。",
        "不記錄數值；這筆記錄不會計入曲線、總量和耐受性。",
    ),
    "approximately %@ %@": ("大约 %@ %@", "大約 %@ %@"),
    # The ± on an estimated amount: the field's label, then VoiceOver's reading
    # of a dose ("10 mg, give or take 1") and of the quick-log pill.
    "Might be off by": ("误差范围", "誤差範圍"),
    # ---- Label scanner (camera → QuickLog) ----
    "Regular": ("常规", "常規"),
    # QuickLog "Form" pill accessibility label — the isomer × release form selector.
    "Formulation": ("剂型", "劑型"),
    # QuickLog brand picker — release group + niche-brand submenu.
    "Extended-release": ("缓释", "緩釋"),
    "More…": ("更多…", "更多…"),
    "Scan a label": ("扫描标签", "掃描標籤"),
    "Close scanner": ("关闭扫描", "關閉掃描"),
    "Point at a barcode or label, then tap a highlighted area": (
        "对准条形码或标签，然后轻点高亮区域",
        "對準條碼或標籤，然後點一下醒目提示的區域",
    ),
    "Add to Log": ("添加到记录", "新增至記錄"),
    "Scan Again": ("重新扫描", "重新掃描"),
    "No match": ("无匹配", "無符合項目"),
    "Point the camera at the printed drug name.": (
        "将相机对准印刷的药品名称。",
        "將相機對準印刷的藥品名稱。",
    ),
    "Camera Access Needed": ("需要相机权限", "需要相機權限"),
    "Scanning Unavailable": ("无法扫描", "無法掃描"),
    "Enable camera access in Settings to scan medication labels.": (
        "在“设置”中允许相机访问以扫描药品标签。",
        "在「設定」中允許相機存取以掃描藥品標籤。",
    ),
    "Label scanning isn't available on this device.": (
        "此设备不支持标签扫描。",
        "此裝置不支援標籤掃描。",
    ),
    # ---------------------------------------------------------------
    # I.ref — GABA withdrawal reference card (WithdrawalReferenceView).
    # Population-level relapse/rebound/withdrawal taxonomy + onset bands.
    # ---------------------------------------------------------------
    "long-acting": ("长效", "長效"),
    "intermediate": ("中效", "中效"),
    "short-acting": ("短效", "短效"),
    # ---------------------------------------------------------------
    # Live Activity timer labels (PiruLiveActivityExtension has its own catalog),
    # then class signatures, Insights › Usage, med-time consequence + heavy-tier
    # band + combination metabolites, and the Sources ledger.
    # ---------------------------------------------------------------
    # ---- Class signatures on the substance detail screen ----
    "Efficacy axis": ("效能轴", "效能軸"),
    "Measurement basis": ("测量基准", "測量基準"),
    "Release EC₅₀": ("释放 EC₅₀", "釋放 EC₅₀"),
    "Functional EC₅₀": ("功能 EC₅₀", "功能 EC₅₀"),
    "Reuptake IC₅₀": ("再摄取 IC₅₀", "再攝取 IC₅₀"),
    "Binding Kᵢ": ("结合 Kᵢ", "結合 Kᵢ"),
    "release EC₅₀": ("释放 EC₅₀", "釋放 EC₅₀"),
    "functional EC₅₀": ("功能 EC₅₀", "功能 EC₅₀"),
    "reuptake-inhibition IC₅₀": ("再摄取抑制 IC₅₀", "再攝取抑制 IC₅₀"),
    "binding Kᵢ": ("结合 Kᵢ", "結合 Kᵢ"),
    "inhibition IC₅₀": ("抑制 IC₅₀", "抑制 IC₅₀"),
    "efficacy τ": ("效能 τ", "效能 τ"),
    "intrinsic activity": ("内在活性", "內在活性"),
    "Emax": ("Emax", "Emax"),
    "Full agonist": ("完全激动剂", "完全促效劑"),
    "Partial agonist": ("部分激动剂", "部分促效劑"),
    "no activation": ("无激活", "無活化"),
    "full activation": ("完全激活", "完全活化"),
    "full activation · %@": ("完全激活 · %@", "完全活化 · %@"),
    "mixed species": ("混合物种", "混合物種"),
    "one panel": ("同一组实验", "同一組實驗"),
    "one study": ("同一研究", "同一研究"),
    "across studies": ("跨研究", "跨研究"),
    "different study": ("不同研究", "不同研究"),
    "perception": ("感知", "感知"),
    "body": ("身体", "身體"),
    "balanced": ("均衡", "均衡"),
    "%@ to %@ balance": ("%1$@ 与 %2$@ 的平衡", "%1$@ 與 %2$@ 的平衡"),
    "%@ vs %@": ("%1$@ 对 %2$@", "%1$@ 對 %2$@"),
    "%@ at %@": ("%1$@ 于 %2$@", "%1$@ 於 %2$@"),
    "Transporter potency share": ("转运体效价占比", "轉運體效價占比"),
    # ---- Insights › Usage, the analytical sections ----
    "1Y": ("1年", "1年"),
    "Activity heatmap": ("活动热力图", "活動熱力圖"),
    "Day of week": ("星期分布", "星期分佈"),
    "Hour of day": ("时段分布", "時段分佈"),
    "Hour": ("小时", "小時"),
    "Selected": ("已选中", "已選取"),
    "Per week": ("每周", "每週"),
    "%@/wk": ("%@/周", "%@/週"),
    "Dose levels": ("剂量档位", "劑量檔位"),
    "Dose levels over time": ("剂量档位随时间变化", "劑量檔位隨時間變化"),
    "Substance trends": ("物质趋势", "物質趨勢"),
    "Used together": ("同时使用", "同時使用"),
    "Hidden": ("已隐藏", "已隱藏"),
    "Entries per week, 7-day rolling average": (
        "每周记录数，7 天滚动平均",
        "每週記錄數，7 天滾動平均",
    ),
    "Entries per week, 4-week rolling average": (
        "每周记录数，4 周滚动平均",
        "每週記錄數，4 週滾動平均",
    ),
    "Common doses per week, 7-day rolling average": (
        "每周中等剂量数，7 天滚动平均",
        "每週中等劑量數，7 天滾動平均",
    ),
    "Common doses per week, 4-week rolling average": (
        "每周中等剂量数，4 周滚动平均",
        "每週中等劑量數，4 週滾動平均",
    ),
    "Common doses": (
        "中等剂量",
        "中等劑量",
    ),
    "Common doses per day": (
        "每天中等剂量数",
        "每天中等劑量數",
    ),
    "No common dose defined for these substances": (
        "这些物质未定义中等剂量",
        "這些物質未定義中等劑量",
    ),
    "No common dose defined": (
        "未定义中等剂量",
        "未定義中等劑量",
    ),
    "%@ common-dose units across %lld entries": (
        "%@ 个中等剂量单位，共 %lld 条记录",
        "%@ 個中等劑量單位，共 %lld 筆記錄",
    ),
    "No entries in this window": ("此时间范围内没有记录", "此時間範圍內沒有記錄"),
    "Nothing logged in this window": ("此时间范围内没有记录", "此時間範圍內沒有記錄"),
    "No pairs in this class": ("此类别下没有组合", "此類別下沒有組合"),
    "Nothing in This Range": ("此范围内没有数据", "此範圍內沒有資料"),
    "Pick a longer time range to see your history.": (
        "选择更长的时间范围以查看历史记录。",
        "選擇更長的時間範圍以查看歷史記錄。",
    ),
    "Not enough history yet": ("历史记录还不够", "歷史記錄還不夠"),
    "Show all %lld": ("显示全部 %lld 项", "顯示全部 %lld 項"),
    "Show fewer": ("收起", "收起"),
    "Clear selected day": ("清除所选日期", "清除所選日期"),
    "every %@ days": ("每 %@ 天一次", "每 %@ 天一次"),
    "up %lld percent": ("上升百分之 %lld", "上升百分之 %lld"),
    "down %lld percent": ("下降百分之 %lld", "下降百分之 %lld"),
    "%@ entries per day": ("每日 %@ 条记录", "每日 %@ 筆記錄"),
    "%lld entries": ("%lld 条记录", "%lld 筆記錄"),
    "%lld distinct substances": ("%lld 种不同物质", "%lld 種不同物質"),
    "%lld entries, %@ versus the previous period": (
        "%1$lld 条记录，较上一期%2$@",
        "%1$lld 筆記錄，較上一期%2$@",
    ),
    "%lld entries, busiest around %@": (
        "%1$lld 条记录，%2$@前后最密集",
        "%1$lld 筆記錄，%2$@前後最密集",
    ),
    "%@ common-dose units, busiest around %@": (
        "%1$@ 个中等剂量单位，%2$@前后最密集",
        "%1$@ 個中等劑量單位，%2$@前後最密集",
    ),
    "%@ common-dose units": (
        "%@ 个中等剂量单位",
        "%@ 個中等劑量單位",
    ),
    "%lld entries: %@": ("%1$lld 条记录：%2$@", "%1$lld 筆記錄：%2$@"),
    "%lld days together, %lld percent of the days either was logged": (
        "共同出现 %1$lld 天，占任一方被记录天数的百分之 %2$lld",
        "共同出現 %1$lld 天，佔任一方被記錄天數的百分之 %2$lld",
    ),
    "%@ rising to %@ per week": ("%1$@ 上升至每周 %2$@", "%1$@ 上升至每週 %2$@"),
    "%@ falling to %@ per week": ("%1$@ 下降至每周 %2$@", "%1$@ 下降至每週 %2$@"),
    "%@ steady at %@ per week": ("%1$@ 稳定在每周 %2$@", "%1$@ 穩定在每週 %2$@"),
    "%@ rising to %@ per day": ("%1$@ 上升至每天 %2$@", "%1$@ 上升至每天 %2$@"),
    "%@ falling to %@ per day": ("%1$@ 下降至每天 %2$@", "%1$@ 下降至每天 %2$@"),
    "%@ steady at %@ per day": ("%1$@ 稳定在每天 %2$@", "%1$@ 穩定在每天 %2$@"),
    "%@ with %@": ("%1$@ 与 %2$@", "%1$@ 與 %2$@"),
    "%@ %lld percent": ("%1$@ 百分之 %2$lld", "%1$@ 百分之 %2$lld"),
    "%lld %@": ("%1$lld %2$@", "%1$lld %2$@"),
    "%lld. %@": ("%1$lld. %2$@", "%1$lld. %2$@"),
    "%lld/%lld": ("%1$lld/%2$lld", "%1$lld/%2$lld"),
    "Entries by hour of day": ("按时段统计的记录", "依時段統計的記錄"),
    "Days with entries are listed one by one. Select a day to filter the hour chart below.": (
        "有记录的日期会逐一列出。选择某一天可筛选下方的时段图表。",
        "有記錄的日期會逐一列出。選擇某一天可篩選下方的時段圖表。",
    ),
    "Toggles this substance's line": ("切换该物质的曲线显示", "切換該物質的曲線顯示"),
    # ---- Med times, heavy-tier band, combination metabolites ----
    "heavy": ("大剂量", "大劑量"),
    "This curve reaches the heavy dose range": ("此曲线达到大剂量区间", "此曲線達到大劑量區間"),
    "Formed With": ("联合生成", "聯合生成"),
    "A third compound your body makes from this dose and something else in the session, not from either alone.": (
        "你的身体用这次剂量和本场中的另一种物质生成的第三种化合物，单独任何一种都不会产生。",
        "你的身體用這次劑量和本場中的另一種物質生成的第三種化合物，單獨任何一種都不會產生。",
    ),
    # ---- Sources screen ledger ----
    "dose": ("剂量", "劑量"),
    "duration": ("持续时间", "持續時間"),
    "effects": ("效应", "效應"),
    "overview": ("概述", "概述"),
    "pharmacology": ("药理学", "藥理學"),
    "pharmacokinetics": ("药代动力学", "藥物動力學"),
    "tolerance": ("耐受性", "耐受性"),
    "prescribing": ("处方信息", "處方資訊"),
    "interactions": ("相互作用", "交互作用"),
    "chemistry": ("化学", "化學"),
    "names & tags": ("名称与标签", "名稱與標籤"),
    "supplies %@": ("提供 %@", "提供 %@"),
    "licensed %@": ("授权协议 %@", "授權條款 %@"),
    # Substance detail: the dose/effects split, the dose-source comparison
    # sheet, the folded Prescribing card, and the Log button under the dose card.
    "Fewer": ("收起", "收起"),
    "About metabolites": ("关于代谢物", "關於代謝物"),
    "%@ · %lld sources": ("%1$@ · %2$lld 个来源", "%1$@ · %2$lld 個來源"),
    "Every bar is drawn on the same scale. Piru shows the source you rank highest.": (
        "所有条形按同一刻度绘制。Piru 显示你排序最高的来源。",
        "所有長條按同一刻度繪製。Piru 顯示你排序最高的來源。",
    ),
    "%@ · %@ · %lld sources": ("%1$@ · %2$@ · %3$lld 个来源", "%1$@ · %2$@ · %3$lld 個來源"),
    # Card overflow menu.
    "More actions": ("更多操作", "更多操作"),
    # Substance detail: header chips, dose card, bar-first pharmacology,
    # tappable metabolites.
    "Also known as %@.": ("又称 %@。", "又稱 %@。"),
    "Also known as %@, and %lld other names.": (
        "又称 %@，以及另外 %lld 个名称。",
        "又稱 %@，以及另外 %lld 個名稱。",
    ),
    "Effect over time: rises over the come-up, plateaus at peak, then falls.": (
        "效果随时间变化：在上升期逐渐增强，在高峰期保持平稳，随后减弱。",
        "效果隨時間變化：在上升期逐漸增強，在高峰期保持平穩，隨後減弱。",
    ),
    "Duration of action": ("作用持续时间", "作用持續時間"),
    "reuptake": ("再摄取", "再攝取"),
    "via %@": ("经 %@", "經 %@"),
    "Opens %@": ("打开 %@", "開啟 %@"),
    # Inventory manager: collapsible class sections + class arrangement.
    "Arrange Classes": ("排列类别", "排列類別"),
    "Arrange Classes…": ("排列类别…", "排列類別…"),
    "Collapse All": ("全部收起", "全部收合"),
    "Expand All": ("全部展开", "全部展開"),
    # Inventory manager: search, sort, filter, group-by-class.
    "Search Inventory": ("搜索库存", "搜尋庫存"),
    "Sort By": ("排序方式", "排序方式"),
    "Supply Level": ("存量水平", "存量水準"),
    "Recently Updated": ("最近更新", "最近更新"),
    "Manual": ("手动", "手動"),
    "Group by Class": ("按类别分组", "按類別分組"),
    "Status": ("状态", "狀態"),
    "Class": ("类别", "類別"),
    "In Stock": ("有库存", "有庫存"),
    "Remove filter": ("移除筛选", "移除篩選"),
    "No Matching Items": ("无匹配项目", "無符合項目"),
    "No tracked substance matches the current search and filters.": (
        "没有符合当前搜索和筛选条件的追踪物质。",
        "沒有符合目前搜尋與篩選條件的追蹤物質。",
    ),
    # Source-priority screen.
    "Reset": ("重置", "重設"),
    "%@, priority %lld": (
        "%1$@，优先级 %2$lld",
        "%1$@，優先順序 %2$lld",
    ),
    # Source-attribution explainer + priority surfacing.
    "Shown": ("采用", "採用"),
    "Manage source priority": (
        "管理来源优先级",
        "管理來源優先順序",
    ),
    "Where this comes from": (
        "这些来自哪里",
        "這些來自哪裡",
    ),
    "Source Priority": (
        "来源优先级",
        "來源優先順序",
    ),
    "Piru shows the highest-priority source you've enabled that has this data, and you choose the order.": (
        "Piru 会显示你已启用的、拥有该数据的最高优先级来源，顺序由你决定。",
        "Piru 會顯示你已啟用的、擁有該資料的最高優先順序來源，順序由你決定。",
    ),
    "Higher-priority sources that don't list this field are skipped.": (
        "优先级更高但未提供此项的来源会被跳过。",
        "優先順序更高但未提供此項的來源會被跳過。",
    ),
    "Open %@ page": ("打开 %@ 页面", "開啟 %@ 頁面"),
    "Explains why this source was used and lets you reorder sources": (
        "说明为何采用此来源，并可重新排序来源",
        "說明為何採用此來源，並可重新排序來源",
    ),
    # Share card: effects-mode toggle and effects section.
    "Minimal": ("简约", "簡約"),
    "Standard": ("标准", "標準"),
    "Rich": ("详尽", "詳盡"),
    "EFFECT OVER TIME": ("效应时程", "效應時程"),
    "Most common effects · by dose": ("最常见效应 · 按剂量", "最常見效應 · 按劑量"),
    "release": ("释放", "釋放"),
    "uptake": ("再摄取", "再攝取"),
    "Reported effects": ("报告的效应", "報告的效應"),
    "Most reported": ("最多报告", "最多報告"),
    # Notifications management screen: per-type toggles.
    "Pause All Notifications": ("暂停所有通知", "暫停所有通知"),
    "Safety & Supplies": ("安全与库存", "安全與庫存"),
    "Session Alerts": (
        "场次提醒",
        "場次提醒",
    ),
    "All on": ("全部开启", "全部開啟"),
    "All off": ("全部关闭", "全部關閉"),
    "Comedown": ("低谷期", "低谷期"),
    "Hydration": ("补水", "補水"),
    "Sleep": ("睡眠", "睡眠"),
    "Phase": ("阶段", "階段"),
    "Remove Last": ("移除最后一个", "移除最後一個"),
    "5 min": ("5 分钟", "5 分鐘"),
    "10 min": ("10 分钟", "10 分鐘"),
    "15 min": ("15 分钟", "15 分鐘"),
    "20 min": ("20 分钟", "20 分鐘"),
    "30 min": ("30 分钟", "30 分鐘"),
    "45 min": ("45 分钟", "45 分鐘"),
    "60 min": ("60 分钟", "60 分鐘"),
    "Timed from the typical onset and duration of each dose you log, for its substance and route. These are estimates from published data. Piru doesn't sense anything.": (
        "按你记录的每一剂所属物质和给药途径，根据典型的起效时间和持续时间计时。这些是基于已发表数据的估算。Piru 并不检测你身上的任何东西。",
        "按你記錄的每一劑所屬物質和給藥途徑，根據典型的起效時間和持續時間計時。這些是基於已發表資料的估算。Piru 並不偵測你身上的任何東西。",
    ),
    "Totals include scheduled meds, as-needed doses, and everything else.": (
        "总量包括定时用药、按需用药及其他所有剂量。",
        "總量包括定時用藥、按需用藥及其他所有劑量。",
    ),
    "Notifications Enabled": ("通知已开启", "通知已開啟"),
    "Notifications Are Off": ("通知已关闭", "通知已關閉"),
    "Allow Notifications": ("允许通知", "允許通知"),
    "Checking Permission…": ("正在检查权限…", "正在檢查權限…"),
    "Next: %@": ("下一次：%@", "下一次：%@"),
    "Hydration Reminders": ("补水提醒", "補水提醒"),
    "Sleep Reminders": ("睡眠提醒", "睡眠提醒"),
    "Phase Alerts": ("阶段提醒", "階段提醒"),
    "Cumulative Dose Warnings": ("累积剂量警告", "累積劑量警告"),
    "Low Stock Alerts": ("低库存提醒", "低庫存提醒"),
    "Notification Settings": ("通知设置", "通知設定"),
    # Notifications: occurrences, next dose, quiet hours, actions, progressive
    # onboarding.
    "Quiet Hours": ("勿扰时段", "勿擾時段"),
    "Start time": ("开始时间", "開始時間"),
    "End time": ("结束时间", "結束時間"),
    "Start": ("开始", "開始"),
    "End": ("结束", "結束"),
    "Skip Today": ("今天跳过", "今天跳過"),
    # Snooze-style routine follow-up reminders.
    "Time Sensitive": ("时效性通知", "時效性通知"),
    "Time Sensitive notifications can break through Focus modes and the notification summary. Turn off any you'd rather have wait.": (
        "时效性通知可以突破专注模式和通知摘要。不希望立即送达的可以在这里关闭。",
        "時效性通知可以突破專注模式和通知摘要。不希望立即送達的可以在這裡關閉。",
    ),
    "%lld min later": ("%lld 分钟后", "%lld 分鐘後"),
    "%lld h later": ("%lld 小时后", "%lld 小時後"),
    "Releaser": ("释放剂", "釋放劑"),
    "start": ("起始", "起始"),
    # Pill picker — branded fixed-strength meds logged as tablets/capsules.
    "extended-release": ("缓释", "緩釋"),
    "immediate-release": ("速释", "速釋"),
    "depot": ("长效", "長效"),
    "%@ tablet": ("%@ 片", "%@ 錠"),
    "%@ tablets": ("%@ 片", "%@ 錠"),
    "%@ capsule": ("%@ 粒", "%@ 粒"),
    "%@ capsules": ("%@ 粒", "%@ 粒"),
    "Custom milligrams": ("自定义毫克", "自訂毫克"),
    "Fewer pills": ("减少药片", "減少藥片"),
    "More pills": ("增加药片", "增加藥片"),
    "Quantity": ("数量", "數量"),
    # Apple Health vitals overlay — heart rate / blood pressure on sessions.
    "Heart rate": ("心率", "心率"),
    "Blood pressure": ("血压", "血壓"),
    "Connect Apple Health": ("连接“健康”App", "連接「健康」App"),
    # Apple Health onboarding step.
    "Sync": (
        "同步",
        "同步",
    ),
    "Connecting…": ("连接中…", "連線中…"),
    "Alcohol": ("酒精", "酒精"),
    # Apple Health settings and the session vitals discovery banner.
    "Dismiss": ("关闭", "關閉"),
    # Apple Health settings: weight footnotes by source.
    "Use the average (%@)": ("使用平均值（%@）", "使用平均值（%@）"),
    "Show heart data on sessions": (
        "在场次中显示心脏数据",
        "在場次中顯示心臟資料",
    ),
    "On": ("开", "開"),
    "Off": ("关", "關"),
    "avg %lld · peak %lld bpm": ("平均 %lld · 峰值 %lld bpm", "平均 %lld · 峰值 %lld bpm"),
    "%lld bpm": ("%lld bpm", "%lld bpm"),
    "Elevated vs your resting %lld bpm": ("高于静息心率 %lld bpm", "高於靜息心率 %lld bpm"),
    "In line with your resting %lld bpm": ("与静息心率 %lld bpm 相当", "與靜息心率 %lld bpm 相當"),
    "Heart rate %lld rising to %lld beats per minute": (
        "心率 %lld，升至每分钟 %lld 次",
        "心率 %lld，升至每分鐘 %lld 次",
    ),
    "Heart rate %lld falling to %lld beats per minute": (
        "心率 %lld，降至每分钟 %lld 次",
        "心率 %lld，降至每分鐘 %lld 次",
    ),
    "Heart rate %lld beats per minute, no clear change": (
        "心率每分钟 %lld 次，无明显变化",
        "心率每分鐘 %lld 次，無明顯變化",
    ),
    "overlaps %@": ("与 %@ 重叠", "與 %@ 重疊"),
    # Share sheet previews + session image.
    "Cumulative": ("累计", "累計"),
    "Image": ("图片", "圖片"),
    # Export any session (historical).
    "Session Report": (
        "场次报告",
        "場次報告",
    ),
    "Session Data": (
        "场次数据",
        "場次資料",
    ),
    "View session image": (
        "查看场次图片",
        "查看場次圖片",
    ),
    "Tap to edit": ("轻点编辑", "點一下編輯"),
    # The "Share Session" sheet and its entry points.
    "Share Session": (
        "分享场次",
        "分享場次",
    ),
    "Share session": (
        "分享场次",
        "分享場次",
    ),
    "Session Image": (
        "场次图片",
        "場次圖片",
    ),
    "PDF": ("PDF", "PDF"),
    "Markdown": ("Markdown", "Markdown"),
    "Share": ("分享", "分享"),
    "Share Current State…": ("分享当前状态…", "分享目前狀態…"),
    # Session state export — PDF report + Markdown.
    "Session Snapshot": (
        "场次快照",
        "場次快照",
    ),
    "Generated": ("生成时间", "產生時間"),
    "Session started %@ · %@ in progress": (
        "场次开始于 %1$@ · %2$@ 进行中",
        "場次開始於 %1$@ · %2$@ 進行中",
    ),
    "Right now: subjective state": (
        "此刻：主观感受",
        "此刻：主觀感受",
    ),
    "Elimination": ("消除", "消除"),
    "Taken": ("已服用", "已服用"),
    "Skipped": ("已跳过", "已跳過"),
    "Skipped for today": ("今天已跳过", "今天已跳過"),
    "Intensity": ("强度", "強度"),
    "Next": ("下一步", "下一步"),
    "baseline": ("基线", "基線"),
    "gone": ("已消除", "已消除"),
    "50% eliminated": ("消除 50%", "消除 50%"),
    "90% eliminated": ("消除 90%", "消除 90%"),
    "zero-order": ("零级动力学", "零級動力學"),
    # Opioid Equivalence, Pharma Table, and Insights/Education.
    "Loading pharmacology…": ("正在加载药理学数据…", "正在載入藥理學資料…"),
    "Targets": ("靶点", "靶點"),
    "Potency": ("效价", "效價"),
    "Show": ("显示", "顯示"),
    "All substances": ("所有物质", "所有物質"),
    "Filters and columns": (
        "筛选与列",
        "篩選與欄位",
    ),
    "mechanism of action": ("作用机制", "作用機制"),
    "primary receptor targets": ("主要受体靶点", "主要受體靶點"),
    "primary target potency": ("主要靶点效价", "主要靶點效價"),
    "Related": ("相关", "相關"),
    "Model a single dose's decay over time": (
        "模拟单次剂量随时间的衰减",
        "模擬單次劑量隨時間的衰減",
    ),
    "entries": ("条记录", "筆記錄"),
    "%@/day": ("%@/天", "%@/天"),
    "%@ this month": ("本月 %@", "本月 %@"),
    "This month's adherence calendar": ("本月依从性日历", "本月依從性日曆"),
    "Morphine": ("吗啡", "嗎啡"),
    "Codeine": ("可待因", "可待因"),
    "Tramadol": ("曲马多", "曲馬多"),
    "Tapentadol": ("他喷他多", "他噴他多"),
    "Methadone": ("美沙酮", "美沙酮"),
    "Buprenorphine": ("丁丙诺啡", "丁丙諾啡"),
    "%lld%% tolerance": ("耐受 %lld%%", "耐受 %lld%%"),
    "Education": ("学习", "學習"),
    "How dosing, tolerance, and recovery work": (
        "了解给药、耐受与恢复的原理",
        "了解給藥、耐受與恢復的原理",
    ),
    "Expand": ("展开", "展開"),
    "%@ + %@": ("%@ + %@", "%@ + %@"),
    "Search substances": ("搜索物质", "搜尋物質"),
    "Has half-life": ("有半衰期数据", "有半衰期資料"),
    "Sort by substance name": ("按物质名称排序", "按物質名稱排序"),
    "Sort by %@": ("按 %@ 排序", "按 %@ 排序"),
    "Not sorted": ("未排序", "未排序"),
    "Sorted ascending": ("升序排列", "升序排列"),
    "Sorted descending": ("降序排列", "降序排列"),
    "No substances match these filters.": (
        "没有物质符合这些筛选条件。",
        "沒有物質符合這些篩選條件。",
    ),
    "Tmax": ("Tmax", "Tmax"),
    "Cmax": ("Cmax", "Cmax"),
    "Vd": ("Vd", "Vd"),
    "half-life": ("半衰期", "半衰期"),
    "time to peak": ("达峰时间", "達峰時間"),
    "bioavailability": ("生物利用度", "生體可用率"),
    "maximum concentration": ("最高血药浓度", "最高血中濃度"),
    "protein binding": ("血浆蛋白结合", "血漿蛋白結合"),
    "volume of distribution": ("分布容积", "分佈容積"),
    "clearance": ("清除率", "清除率"),
    "%@ h": ("%@ 小时", "%@ 小時"),
    "%@ min": ("%@ 分钟", "%@ 分鐘"),
    "Why effects fade and how receptors recover": (
        "为何效果减弱以及受体如何恢复",
        "為何效果減弱以及受體如何恢復",
    ),
    "Browse pharmacokinetics for every substance": (
        "浏览每种物质的药代动力学",
        "瀏覽每種物質的藥物動力學",
    ),
    # Tolerance: stimulant CV two-mechanism copy and Insights card.
    # Alcohol by-drink logging — preset list, steppers, a11y labels.
    "Drink": ("饮品", "飲品"),
    "Choose drink": ("选择饮品", "選擇飲品"),
    "Opens your drink presets": ("打开你的饮品预设", "開啟你的飲品預設"),
    "Fixed serving size": ("固定分量", "固定份量"),
    "Name (e.g. IPA)": ("名称（如 IPA）", "名稱（如 IPA）"),
    "Drink emoji": ("饮品表情", "飲品表情"),
    "Lower strength": ("降低浓度", "降低濃度"),
    "Raise strength": ("提高浓度", "提高濃度"),
    "Lower volume": ("减少容量", "減少容量"),
    "Raise volume": ("增加容量", "增加容量"),
    "Drink: %@": ("饮品：%@", "飲品：%@"),
    "Log %@, %@": ("记录 %@，%@", "記錄 %@，%@"),
    # Tolerance tool toolbar: Mail-style options menu and per-substance mode.
    # "By mechanism" is in the tolerance-explainer block below.
    "By substance": ("按物质", "按物質"),
    "Show less": ("收起", "收起"),
    "Calculating each substance's contribution…": (
        "正在计算每种物质的贡献……",
        "正在計算每種物質的貢獻……",
    ),
    "Each card is that substance's own contribution. Mechanisms are shared, so your overall level (the chart above, or By mechanism) can be higher.": (
        "每张卡片是该物质自身的贡献。机制是共享的，所以你的整体水平（上方图表或“按机制”）可能更高。",
        "每張卡片是該物質自身的貢獻。機制是共享的，所以你的整體水平（上方圖表或「按機制」）可能更高。",
    ),
    # Onboarding: the first-run flow (welcome, privacy, tour, depth, weight, reminders, import, done, tips).
    "Not Now": ("暂不", "暫不"),
    "Morning": ("上午", "上午"),
    "Afternoon": ("下午", "下午"),
    "Evening": ("晚上", "晚上"),
    "Night": ("夜间", "夜間"),
    "Half-Life": ("半衰期", "半衰期"),
    "Your body weight": ("你的体重", "你的體重"),
    "Continue": ("继续", "繼續"),
    # Substance inventory tracking: manager, detail, restock/edit forms, stock cards, widget.
    "Inventory": ("库存", "庫存"),
    "No Inventory Yet": ("还没有库存", "尚無庫存"),
    "Track a substance to see how much you have left as you log doses.": (
        "追踪某种物质，随着记录剂量查看剩余用量。",
        "追蹤某種物質，隨著記錄劑量查看剩餘用量。",
    ),
    "Track a Substance": ("追踪物质", "追蹤物質"),
    "Track Substance": ("追踪物质", "追蹤物質"),
    "Restock · %@": ("补充 · %@", "補充 · %@"),
    "Track · %@": ("追踪 · %@", "追蹤 · %@"),
    "Add Inventory Item": ("添加库存项目", "新增庫存項目"),
    "Track how much you have on hand": ("追踪你的现有用量", "追蹤你的現有用量"),
    "Starting amount": ("初始数量", "初始數量"),
    "Amount added": ("补充数量", "補充數量"),
    "Use as baseline": ("用作基准量", "用作基準量"),
    "Set as new baseline": ("设为新基准量", "設為新基準量"),
    "Custom substance. Its doses count by exact name match.": (
        "自定义物质。其剂量按名称精确匹配计入。",
        "自訂物質。其劑量按名稱精確匹配計入。",
    ),
    "Stock of": ("库存类型", "庫存類型"),
    "Restock": ("补充", "補充"),
    "Track": ("追踪", "追蹤"),
    "Not tracked": ("未追踪", "未追蹤"),
    "On hand": ("现有量", "現有量"),
    "Single dose": ("单次剂量", "單次劑量"),
    "History": ("历史记录", "歷史記錄"),
    "Initial": ("初始量", "初始量"),
    "Adjustment": ("校正", "校正"),
    "Out": ("用尽", "用盡"),
    "Out of stock": ("库存用尽", "庫存用盡"),
    "Run-out estimate": ("用尽预估", "用盡預估"),
    "How this is calculated": ("如何计算", "如何計算"),
    "Daily avg %@": ("日均 %@", "日均 %@"),
    "Single dose %@ %@ · daily avg %@": ("单次剂量 %@ %@ · 日均 %@", "單次劑量 %@ %@ · 日均 %@"),
    "Doses in other units aren't counted.": ("其他单位的剂量不计入。", "其他單位的劑量不計入。"),
    "last dose %@": ("上次剂量 %@", "上次劑量 %@"),
    "~%lld doses left": ("剩约 %lld 次", "剩約 %lld 次"),
    "~%lld doses · %@ left": ("剩约 %lld 次 · %@", "剩約 %lld 次 · %@"),
    "%@, %@ %@ in stock": ("%@，库存 %@ %@", "%@，庫存 %@ %@"),
    "%@, %@ %@ in stock, low": ("%@，库存 %@ %@，偏低", "%@，庫存 %@ %@，偏低"),
    "%@, out of stock": ("%@，库存用尽", "%@，庫存用盡"),
    "Increase": ("增加", "增加"),
    "Decrease": ("减少", "減少"),
    "You're out of %@. Restock when you can.": (
        "你的 %@ 已用尽。方便时再补上。",
        "你的 %@ 已用盡。方便時再補上。",
    ),
    "Nothing tracked": ("未追踪任何物质", "未追蹤任何物質"),
    # Positional specifiers: English orders (remaining, unit, substance) and zh
    # leads with the substance. Never a bare "共 %@": it renders the drug name
    # as a "total" quantity.
    "Out of %@": ("%@已用尽", "%@已用盡"),
    "Running low on %@": ("%@所剩不多", "%@所剩不多"),
    "%@ of %@ %@ remaining": ("剩 %1$@，共 %2$@ %3$@", "剩 %1$@，共 %2$@ %3$@"),
    # Pharmacology card: the nav-bar detail-level (tier) switcher and merged card.
    "Pharmacology": ("药理学", "藥理學"),
    # Class-specific receptor-panel heroes (opioid / benzo / dissociative).
    "Minor / off-targets": ("次要／脱靶", "次要／脫靶"),
    "Full μ-opioid agonist": (
        "μ-阿片受体完全激动剂",
        "μ-鴉片受體完全促效劑",
    ),
    "Partial μ-opioid agonist": (
        "μ-阿片受体部分激动剂",
        "μ-鴉片受體部分促效劑",
    ),
    "μ-opioid antagonist": (
        "μ-阿片受体拮抗剂",
        "μ-鴉片受體拮抗劑",
    ),
    "GABA-A positive modulator": ("GABA-A 正向调节剂", "GABA-A 正向調節劑"),
    "Amplifies GABA. It doesn't open the channel on its own.": (
        "增强 GABA 的作用。它本身并不打开通道。",
        "增強 GABA 的作用。它本身並不打開通道。",
    ),
    "NMDA channel blocker": ("NMDA 通道阻滞剂", "NMDA 通道阻滯劑"),
    "Lower IC₅₀ / Kᵢ = more potent block.": (
        "IC₅₀／Kᵢ 越低 = 阻断作用越强。",
        "IC₅₀／Kᵢ 越低 = 阻斷作用越強。",
    ),
    "Sedation": ("镇静", "鎮靜"),
    "Anxiolysis": ("抗焦虑", "抗焦慮"),
    "Muscle": ("肌肉松弛", "肌肉鬆弛"),
    "Memory": ("记忆", "記憶"),
    # Grouped receptor-literature table: short transporter-mechanism row labels.
    "Release": ("释放", "釋放"),
    "Reuptake": ("再摄取抑制", "再攝取抑制"),
    # Navigation bar: Share and one overflow "More" menu (Files-app pattern).
    "More": ("更多", "更多"),
    "Personalize Substance…": ("个性化此物质…", "個人化此物質…"),
    # Metabolism card: an elimination row renders as a plain excretion line, never
    # as an "→ unchanged parent [active]" metabolite.
    "Renal excretion": ("经肾排泄", "經腎排泄"),
    "Biliary excretion": ("经胆汁排泄", "經膽汁排泄"),
    # The substance page's 5-HT2B heart-valve warning (ValvularWarningBanner). The class
    # sentence's argument is the class's English display name.
    "Heart-valve risk with repeated use": ("反复使用的心脏瓣膜风险", "反覆使用的心臟瓣膜風險"),
    "Activates the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).": (
        "激活 5-HT2B 受体，这是药物引起心脏瓣膜损害（瓣膜病变）的机制。",
        "活化 5-HT2B 受體，這是藥物引起心臟瓣膜損害（瓣膜病變）的機制。",
    ),
    "Its active metabolite %@ activates the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).": (
        "其活性代谢物 %@ 会激活 5-HT2B 受体，这是药物引起心脏瓣膜损害（瓣膜病变）的机制。",
        "其活性代謝物 %@ 會活化 5-HT2B 受體，這是藥物引起心臟瓣膜損害（瓣膜病變）的機制。",
    ),
    "%@ as a class activate the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).": (
        "%@ 这一类药物会激活 5-HT2B 受体，这是药物引起心脏瓣膜损害（瓣膜病变）的机制。",
        "%@ 這一類藥物會活化 5-HT2B 受體，這是藥物引起心臟瓣膜損害（瓣膜病變）的機制。",
    ),
    "The documented cases come from chronic or frequent use: fenfluramine, the ergot drugs pergolide and cabergoline, and heavy MDMA use.": (
        "已记录的病例都来自长期或频繁使用：芬氟拉明、麦角类药物培高利特和卡麦角林，以及大量使用 MDMA。",
        "已記錄的病例都來自長期或頻繁使用：芬氟拉明、麥角類藥物培高利特和卡麥角林，以及大量使用 MDMA。",
    ),
    # Receptor-strength help sheet: the measurement-aware bands.
    "Measures how tightly the drug grips the target (Ki). A smaller number means a tighter grip: under 100 nM is strong, over 1000 nM is weak.": (
        "衡量药物与靶点结合的紧密程度（Ki）。数值越小，结合越紧密：低于 100 nM 为强，高于 1000 nM 为弱。",
        "衡量藥物與靶點結合的緊密程度（Ki）。數值越小，結合越緊密：低於 100 nM 為強，高於 1000 nM 為弱。",
    ),
    # Metabolic-modulation headlines (no substrate or period: the reader is on the
    # substance's own card) and the per-card help-sheet "about" text.
    "%@ may raise levels": ("%@ 可能升高其血药浓度", "%@ 可能升高其血中濃度"),
    "%@ may lower levels": ("%@ 可能降低其血药浓度", "%@ 可能降低其血中濃度"),
    "How your body breaks the drug down: which liver enzymes do the work, what byproducts (metabolites) form, and whether those are still active. The percentage is each enzyme's rough share of clearance.": (
        "身体如何分解药物：由哪些肝酶完成、生成哪些副产物（代谢物），以及这些代谢物是否仍具活性。百分比是每种酶在清除中的大致占比。",
        "身體如何分解藥物：由哪些肝酶完成、生成哪些副產物（代謝物），以及這些代謝物是否仍具活性。百分比是每種酶在清除中的大致占比。",
    ),
    # Pharmacology card: receptor binding/functional tags, the PK and receptor
    # plain-language help sheet, "Additional Info". Simple-vocabulary register to match
    # the English (the "complex things made understandable" glossary entries).
    "binding": ("结合", "結合"),
    "functional": ("功能", "功能"),
    "Binding": ("结合", "結合"),
    "Functional": ("功能", "功能"),
    "What do these mean?": ("这些是什么意思？", "這些是什麼意思？"),
    "Receptor data": (
        "受体数据",
        "受體資料",
    ),
    "Additional Info": ("更多信息", "更多資訊"),
    "Strength dots": ("强度圆点", "強度圓點"),
    "nM (nanomolar)": ("nM（纳摩尔）", "nM（奈莫耳）"),
    "Human vs animal": (
        "人体与动物数据",
        "人體與動物資料",
    ),
    "These are population averages from research. Your own values vary with genetics, body size, and how the drug is taken.": (
        "这些是研究得出的群体平均值。你的实际数值会因遗传、体型以及用药方式而不同。",
        "這些是研究得出的群體平均值。你的實際數值會因遺傳、體型以及用藥方式而不同。",
    ),
    "Stronger doesn't mean more dangerous. It only measures how tightly the drug grips that one target in the lab.": (
        "更强并不代表更危险。它只衡量在实验室中药物与该靶点结合的紧密程度。",
        "更強並不代表更危險。它只衡量在實驗室中藥物與該靶點結合的緊密程度。",
    ),
    "How much of a dose actually reaches your bloodstream. Swallowing a drug usually delivers less than injecting it.": (
        "一次用药中真正进入血液的比例。口服通常比注射进入血液的量更少。",
        "一次用藥中真正進入血液的比例。口服通常比注射進入血液的量更少。",
    ),
    "The time for your body to clear half of what's left. It takes about five half-lives to clear almost all of it.": (
        "身体清除掉其中一半所需的时间。大约经过五个半衰期才能几乎完全清除。",
        "身體清除掉其中一半所需的時間。大約經過五個半衰期才能幾乎完全清除。",
    ),
    "How fast your body removes the drug, mostly via the liver and kidneys.": (
        "身体清除药物的速度，主要通过肝脏和肾脏。",
        "身體清除藥物的速度，主要透過肝臟和腎臟。",
    ),
    "The highest concentration reached in the blood after a dose.": (
        "一次用药后血液中达到的最高浓度。",
        "一次用藥後血液中達到的最高濃度。",
    ),
    # Pharmacology: monoamine profile / provenance / contraceptive caution /
    # gabapentinoid ceiling. Terminology follows a Chinese
    # clinical-pharmacology register: 5-羟色胺 (not 血清素), 再摄取 (not 重摄取),
    # 激动剂 (not 兴奋剂), 拮抗剂 for receptors; CYP/DAT/SERT/MDMA/α2δ kept in Latin.
    # MonoamineProfileCard — section header + mechanism labels
    "Monoamine Profile": ("单胺特征", "單胺特徵"),
    "Substrate releaser": ("释放剂（转运体底物）", "釋放劑（轉運體底物）"),
    "Reuptake blocker": ("再摄取抑制剂", "再攝取抑制劑"),
    "Mixed (releaser / blocker)": ("混合型（释放剂／抑制剂）", "混合型（釋放劑／抑制劑）"),
    # MonoamineProfileCard — lean labels
    "Balance not characterized (DAT or SERT data missing)": (
        "未能确定平衡（缺少 DAT 或 SERT 数据）",
        "未能確定平衡（缺少 DAT 或 SERT 資料）",
    ),
    "Serotonin-leaning (entactogenic)": ("偏向血清素（共情剂类）", "偏向血清素（共情劑類）"),
    "Balanced, empathogen-like": (
        "较为均衡，类似共情剂",
        "較為均衡，類似共情劑",
    ),
    "Dopamine-leaning, more stimulant in character": (
        "偏向多巴胺，兴奋作用更突出",
        "偏向多巴胺，興奮作用更突出",
    ),
    "Strongly dopaminergic (SERT-sparing)": (
        "强多巴胺能（对 SERT 作用很弱）",
        "強多巴胺能（對 SERT 作用很弱）",
    ),
    "Serotonin": (
        "血清素",
        "血清素",
    ),
    "Dopamine": ("多巴胺", "多巴胺"),
    # MonoamineProfileCard — harm-reduction flags + footnote
    # ProvenanceBadge — method labels + accessibility
    "Rat": ("大鼠", "大鼠"),
    # ContraceptionCautionBanner
    # MetabolicModulation catalog — modafinil / armodafinil as CYP3A4 inducers
    "Modafinil": ("莫达非尼", "莫達非尼"),
    "Armodafinil": ("阿莫达非尼", "阿莫達非尼"),
    # CeilingEffectToolView — gabapentinoid comparison card + readouts
    "Same class, opposite behavior": ("同类药物，行为相反", "同類藥物，行為相反"),
    "Bioavailability versus dose: gabapentin falls as the dose rises, pregabalin stays flat.": (
        "生物利用度随剂量的变化：加巴喷丁随剂量升高而下降，普瑞巴林保持平稳。",
        "生體可用率隨劑量的變化：加巴噴丁隨劑量升高而下降，普瑞巴林保持平穩。",
    ),
    # SaturablePharmacology — gabapentinoid comparison + gabapentin/tramadol profiles
    # Combined depression index
    "Severe": ("严重", "嚴重"),
    "High": ("高", "高"),
    "Moderate": ("中等", "中等"),
    "Estimated from effect curves · %@.": (
        "依据效应曲线估算 · %@。",
        "依據效應曲線估算 · %@。",
    ),
    "%lld of %lld substances from receptor occupancy, the rest estimated from effect curves · %@.": (
        "%lld/%lld 种物质来自受体占有率，其余依据效应曲线估算 · %@。",
        "%lld/%lld 種物質來自受體佔有率，其餘依據效應曲線估算 · %@。",
    ),
    # Effect attenuation
    "serotonin transporter": ("血清素转运体", "血清素轉運體"),
    # Cross-tolerance readout
    # Combination metabolite / cocaethylene
    "Combination Products": (
        "复方制剂",
        "複方製劑",
    ),
    "Cocaethylene": ("可卡乙烯", "古柯乙烯"),
    "Cocaine and alcohol together form cocaethylene, an active stimulant your body makes only while both are present. It lasts noticeably longer than cocaine, so the stimulant effect (and its strain) is drawn out.": (
        "可卡因与酒精同时使用时，身体会生成可卡乙烯，一种只在两者同时存在时才形成的活性兴奋剂。它的持续时间明显长于可卡因，因此兴奋作用（及其带来的负担）会被拉长。",
        "古柯鹼與酒精同時使用時，身體會生成古柯乙烯，一種只在兩者同時存在時才形成的活性興奮劑。它的持續時間明顯長於古柯鹼，因此興奮作用（及其帶來的負擔）會被拉長。",
    ),
    # Metabolic modulation
    "Time to peak": (
        "达峰时间",
        "達峰時間",
    ),
    "Protein binding": (
        "血浆蛋白结合",
        "血漿蛋白結合",
    ),
    "Distribution": (
        "分布容积",
        "分布容積",
    ),
    "Clearance": (
        "清除率",
        "清除率",
    ),
    "Peak level": (
        "峰浓度",
        "峰濃度",
    ),
    "Grapefruit dose logging": ("西柚剂量记录", "葡萄柚劑量記錄"),
    "Metabolism Interactions": ("代谢相互作用", "代謝交互作用"),
    # Off-Target Effects card. The concern chips describe the *consequence*, not
    # the binding strength — a bare 高/低 beside a receptor name would read as
    # affinity, which is the one thing this column never means.
    # ---------------------------------------------------------------
    # "Say what it is, never what it isn't": the English below carries no
    # ", not X" clause, so the Chinese carries no 而非／並非／不是 clause. The
    # negation stays only where it names a belief the reader actively holds:
    # "not medical advice", "not clinical potency", and the tolerance-by-receptor title.
    "Estimates from primary literature.": (
        "数据为原始文献中的估计值。",
        "資料為原始文獻中的估計值。",
    ),
    "Each value comes from its own study, ranked here for scale.": (
        "每个数值都来自各自的研究，此处排列只为呈现量级。",
        "每個數值都來自各自的研究，此處排列只為呈現量級。",
    ),
    "MDA is an active drug of its own, more amphetamine-like, more hallucinogenic and longer-lived than MDMA, so the later hours can feel qualitatively different from the peak.": (
        "MDA 本身就是一种活性药物，比 MDMA 更像苯丙胺、致幻性更强，也更持久，因此后段时间的体验在性质上会与高峰期不同。",
        "MDA 本身就是一種活性藥物，比 MDMA 更像安非他命、致幻性更強，也更持久，因此後段時間的體驗在性質上會與高峰期不同。",
    ),
    "Model estimates from population half-lives and your logged doses. Individual clearance varies. Intensity is relative to each dose's own peak. Not medical advice.": (
        "基于群体半衰期与你记录的剂量的模型估算。个体清除速度各异。强度相对于每次剂量自身的峰值。不构成医疗建议。",
        "基於群體半衰期與你記錄的劑量的模型估算。個體清除速度各異。強度相對於每次劑量自身的峰值。不構成醫療建議。",
    ),
    "%@ acts through %@. The pharmacology below is %@'s.": (
        "%@ 通过 %@ 起效。下方的药理数据来自 %@。",
        "%@ 透過 %@ 起效。下方的藥理資料來自 %@。",
    ),
    "Off-Target Effects": ("脱靶作用", "脫靶作用"),
    "Significant": ("影响明确", "影響明確"),
    "Limited": ("影响有限", "影響有限"),
    "Minor": ("影响轻微", "影響輕微"),
    # Benzodiazepine duration ladder. The caption's negation is deliberate: every
    # reader arrives believing half-life is how long the drug is felt.
    "How Long It Stays": ("在体内停留多久", "在體內停留多久"),
    "Elimination half-life, not how long you feel it.": (
        "消除半衰期，不是你能感觉到的时长。",
        "消除半衰期，不是你能感覺到的時長。",
    ),
    "Metabolite of the above": ("上一项的代谢产物", "上一項的代謝產物"),
    # Antidepressant class card.
    "Drug Class": ("药物类别", "藥物類別"),
    "%lld hours": (
        "%lld小时",
        "%lld小時",
    ),
    "Both raise serotonin, creating a risk of serotonin syndrome (agitation, tremor, sweating, rapid heart rate), highest during the first weeks. This pairing is commonly prescribed under clinical monitoring; SSRIs do not raise lithium levels.": (
        "两者都会升高血清素，因此可能出现血清素综合征（躁动、震颤、出汗、心跳加快），最常见于开始用药的头几周。这个组合本就是医生有意开出并加以监测的；SSRI 不会升高锂的血药浓度。",
        "兩者都會升高血清素，因此可能出現血清素症候群（躁動、顫抖、出汗、心跳加快），最常見於開始用藥的頭幾週。這個組合本就是醫師有意開出並加以監測的；SSRI 不會升高鋰的血中濃度。",
    ),
    "Both raise serotonin, creating a risk of serotonin syndrome (agitation, tremor, sweating, rapid heart rate), highest during the first weeks. This pairing is commonly prescribed under clinical monitoring; SNRIs do not raise lithium levels.": (
        "两者都会升高血清素，因此可能出现血清素综合征（躁动、震颤、出汗、心跳加快），最常见于开始用药的头几周。这个组合本就是医生有意开出并加以监测的；SNRI 不会升高锂的血药浓度。",
        "兩者都會升高血清素，因此可能出現血清素症候群（躁動、顫抖、出汗、心跳加快），最常見於開始用藥的頭幾週。這個組合本就是醫師有意開出並加以監測的；SNRI 不會升高鋰的血中濃度。",
    ),
    "High serotonin load added to lithium's serotonergic activity. The lithium label cites tramadol and fentanyl in this group; serotonin syndrome can develop within hours.": (
        "在锂本身的血清素负荷之上再叠加一份很大的负荷。锂的说明书把曲马多和芬太尼列在这一组里；血清素综合征可在数小时内发作。",
        "在鋰本身的血清素負荷之上再疊加一份很大的負荷。鋰的仿單把特拉瑪竇和吩坦尼列在這一組裡；血清素症候群可在數小時內發作。",
    ),
    "MAOIs block the enzyme that clears serotonin, allowing serotonin to accumulate instead of leveling off. Serotonin syndrome is the primary risk; MAOIs do not raise lithium levels.": (
        "MAOI 阻断清除血清素的酶，因此负荷会不断累积而不是趋于平稳。风险是血清素综合征；MAOI 不会升高锂的血药浓度。",
        "MAOI 阻斷清除血清素的酵素，因此負荷會不斷累積而不是趨於平穩。風險是血清素症候群；MAOI 不會升高鋰的血中濃度。",
    ),
    "In 62 reports of this combination, 47% described a seizure and 39% involved medical attention, compared with 0 of 34 reports for lamotrigine. These are self-reports rather than measured incidence rates, but no other pairing shows a comparable signal.": (
        "在这一组合的62份报告中，47% 描述了癫痫发作，39% 涉及就医，而拉莫三嗪的34份报告中一例也没有。这些都是自我报告，所以这个比例并非实测值，但没有别的组合出现过这样的信号。",
        "在這一組合的62份報告中，47% 描述了癲癇發作，39% 涉及就醫，而拉莫三嗪的34份報告中一例也沒有。這些都是自我報告，所以這個比例並非實測值，但沒有別的組合出現過這樣的訊號。",
    ),
    "MDMA releases large amounts of serotonin and lithium adds serotonergic load, making serotonin syndrome the primary risk. Seizures are reported for lithium with classic psychedelics; MDMA has not been studied similarly.": (
        "MDMA 会大量释放血清素，锂在此之上再加一份，因此主要风险是血清素综合征。锂与经典迷幻剂合用有癫痫发作的报告；MDMA 没有被同样地研究过。",
        "MDMA 會大量釋放血清素，鋰在此之上再加一份，因此主要風險是血清素症候群。鋰與經典迷幻劑合用有癲癇發作的報告；MDMA 沒有被同樣地研究過。",
    ),
    "Selective serotonin reuptake inhibitor": (
        "选择性血清素再摄取抑制剂",
        "選擇性血清素再攝取抑制劑",
    ),
    "Serotonin–noradrenaline reuptake inhibitor": (
        "血清素-去甲肾上腺素再摄取抑制剂",
        "血清素-正腎上腺素再攝取抑制劑",
    ),
    "Noradrenaline reuptake inhibitor": (
        "去甲肾上腺素再摄取抑制剂",
        "正腎上腺素再攝取抑制劑",
    ),
    "Noradrenaline–dopamine reuptake inhibitor": (
        "去甲肾上腺素-多巴胺再摄取抑制剂",
        "正腎上腺素-多巴胺再攝取抑制劑",
    ),
    "Serotonin modulator and stimulator": (
        "血清素调节剂与激动剂",
        "血清素調節劑與促效劑",
    ),
    "Tricyclic antidepressant": ("三环类抗抑郁药", "三環類抗憂鬱藥"),
    "Monoamine oxidase inhibitor": ("单胺氧化酶抑制剂", "單胺氧化酶抑制劑"),
    "Serotonin antagonist and reuptake inhibitor": (
        "血清素拮抗与再摄取抑制剂",
        "血清素拮抗與再攝取抑制劑",
    ),
    "Noradrenergic and specific serotonergic antidepressant": (
        "去甲肾上腺素能与特异性血清素能抗抑郁药",
        "正腎上腺素能與特異性血清素能抗憂鬱藥",
    ),
    "Blocks the serotonin transporter and little else, which is why its effects and its side effects are both mostly serotonergic.": (
        "几乎只阻断血清素转运体，因此它的作用与副作用大多都是血清素能的。",
        "幾乎只阻斷血清素轉運體，因此它的作用與副作用大多都是血清素性的。",
    ),
    "Blocks serotonin and noradrenaline reuptake together. The noradrenaline share grows with dose, so a low dose can behave much like an SSRI.": (
        "同时阻断血清素和去甲肾上腺素的再摄取。去甲肾上腺素那一份随剂量增大，因此低剂量时表现可以很像SSRI。",
        "同時阻斷血清素和正腎上腺素的再攝取。正腎上腺素那一份隨劑量增大，因此低劑量時表現可以很像SSRI。",
    ),
    "Blocks noradrenaline and dopamine reuptake and leaves serotonin alone, which puts it at the activating end of the family.": (
        "阻断去甲肾上腺素和多巴胺的再摄取，不动血清素，因此处于这一类里偏兴奋的一端。",
        "阻斷正腎上腺素和多巴胺的再攝取，不動血清素，因此處於這一類裡偏興奮的一端。",
    ),
    "Blocks 5-HT₂A while weakly inhibiting serotonin reuptake. The receptor block dominates at low doses, which is why trazodone reached far more people as a sleep drug than as an antidepressant.": (
        "阻断5-HT₂A，同时弱抑制血清素再摄取。低剂量时受体阻断占主导，这就是曲唑酮作为助眠药的使用者远多于作为抗抑郁药的原因。",
        "阻斷5-HT₂A，同時弱抑制血清素再攝取。低劑量時受體阻斷佔主導，這就是曲唑酮作為助眠藥的使用者遠多於作為抗憂鬱藥的原因。",
    ),
    "Had grapefruit with this dose": ("此剂量同服了西柚", "此劑量同服了葡萄柚"),
    # Modulator catalog display names and notes
    "Grapefruit": ("西柚", "葡萄柚"),
    "Carbamazepine": ("卡马西平", "卡馬西平"),
    "MDMA": ("MDMA", "MDMA"),
    # Antidepressant + empathogen as a myth-buster: blunting, not serotonin syndrome
    # Serotonergic special cases: evidence-grounded rules
    "Serotonin syndrome risk. These drugs add serotonin on top of an empathogen's surge. Some (tramadol, meperidine) can also trigger seizures.": (
        "血清素综合征风险。这些药物会在共情剂已升高的血清素之上继续增加。部分药物（曲马多、哌替啶）还可能诱发癫痫发作。",
        "血清素症候群風險。這些藥物會在共情劑已升高的血清素之上繼續增加。部分藥物（曲馬多、哌替啶）還可能誘發癲癇發作。",
    ),
    "Serotonin syndrome risk. Two serotonin-raising drugs stacked together.": (
        "血清素综合征风险。两种升高血清素的药物叠加使用。",
        "血清素症候群風險。兩種升高血清素的藥物疊加使用。",
    ),
    "Draft beer can spike blood pressure. In 98 beer samples, every bottled or canned sample was low in tyramine; the four high enough to react with an irreversible MAOI (phenelzine, tranylcypromine) were all draft beers.": (
        "生啤可能让血压骤升。在 98 份啤酒样本中，瓶装和罐装的酪胺含量都很低；高到足以对不可逆 MAOI（苯乙肼、反苯环丙胺）构成风险的 4 份全是生啤。",
        "生啤酒可能讓血壓驟升。在 98 份啤酒樣本中，瓶裝和罐裝的酪胺含量都很低；高到足以對不可逆 MAOI（苯乙肼、反苯環丙胺）構成風險的 4 份全是生啤酒。",
    ),
    "Sertraline and escitalopram showed no added impairment in trials. They did not deepen alcohol's effects on thinking or coordination, though the escitalopram label still advises against drinking.": (
        "舍曲林和艾司西酞普兰在试验中没有带来额外损害。两者都没有加重酒精对思维和协调的影响，不过艾司西酞普兰的说明书仍建议不要饮酒。",
        "舍曲林和艾司西酞普蘭在試驗中沒有帶來額外損害。兩者都沒有加重酒精對思考和協調的影響，不過艾司西酞普蘭的仿單仍建議不要飲酒。",
    ),
    "Added dizziness and drowsiness. Gabapentinoids cause both on their own, and the dronabinol (THC) label warns that drugs causing them add to its effect.": (
        "头晕和嗜睡叠加。加巴喷丁类本身就会引起这两种反应，屈大麻酚（THC）的说明书也提醒，会引起这些反应的药物会加重它的效果。",
        "頭暈和嗜睡疊加。加巴噴丁類本身就會引起這兩種反應，屈大麻酚（THC）的仿單也提醒，會引起這些反應的藥物會加重它的效果。",
    ),
    "Additive increases in heart rate and blood pressure. THC raises heart rate on its own, and the dronabinol (THC) label advises against combining it with amphetamines and similar stimulants.": (
        "心率和血压叠加。THC 本身就会让心率加快，屈大麻酚（THC）的说明书也建议避免与苯丙胺类及类似兴奋剂合用。",
        "心率和血壓疊加。THC 本身就會讓心率加快，屈大麻酚（THC）的仿單也建議避免與安非他命類及類似興奮劑併用。",
    ),
    "Severe respiratory depression. The sodium oxybate (GHB) label lists sedating anti-epileptic drugs among the depressants that raise its risk of respiratory depression and death, and the pregabalin label warns of the same.": (
        "严重呼吸抑制。羟丁酸钠（GHB）的说明书把镇静性抗癫痫药列为会增加呼吸抑制和死亡风险的中枢抑制药之一，普瑞巴林的说明书也有同样的警告。",
        "嚴重呼吸抑制。羥丁酸鈉（GHB）的仿單把鎮靜性抗癲癇藥列為會增加呼吸抑制和死亡風險的中樞抑制藥之一，普瑞巴林的仿單也有同樣的警告。",
    ),
    "Seizure risk at heavy doses. Pregabalin overdoses have caused seizures, and the amphetamine label warns that stimulants can lower the seizure threshold.": (
        "大剂量时有癫痫发作风险。普瑞巴林过量曾引起癫痫发作，苯丙胺的说明书也警告兴奋剂可能降低癫痫发作阈值。",
        "大劑量時有癲癇發作風險。普瑞巴林過量曾引起癲癇發作，安非他命的仿單也警告興奮劑可能降低癲癇發作閾值。",
    ),
    "Serotonin syndrome risk. A serotonin-raising drug stacked with a stimulant; the amphetamine label warns about this pairing.": (
        "血清素综合征风险。升高血清素的药物与兴奋剂叠加；苯丙胺的说明书对这种组合有警告。",
        "血清素症候群風險。升高血清素的藥物與興奮劑疊加；安非他命的仿單對這種組合有警告。",
    ),
    "Sudden unconsciousness and slowed breathing. The sodium oxybate (GHB) label warns that general anesthetics and other depressants raise its risk of respiratory depression and death.": (
        "突然失去意识和呼吸减慢。羟丁酸钠（GHB）的说明书警告，全身麻醉药和其他中枢抑制药会增加它的呼吸抑制和死亡风险。",
        "突然失去意識和呼吸減慢。羥丁酸鈉（GHB）的仿單警告，全身麻醉藥和其他中樞抑制藥會增加它的呼吸抑制和死亡風險。",
    ),
    "Severe drop in blood pressure. Both dilate blood vessels through the nitric oxide pathway, which can cause fainting or reduce oxygen supply to the heart. The sildenafil label contraindicates nitrates and nitrites, including poppers, in any form.": (
        "血压严重下降。两者通过同一条一氧化氮通路舒张血管，可能导致晕厥或心脏缺氧。西地那非的说明书禁止与任何形式的硝酸酯和亚硝酸酯（包括 Poppers）合用。",
        "血壓嚴重下降。兩者透過同一條一氧化氮路徑舒張血管，可能導致昏厥或心臟缺氧。西地那非的仿單禁止與任何形式的硝酸酯和亞硝酸酯（包括 Poppers）併用。",
    ),
    "Serotonin syndrome risk. A serotonin-raising drug stacked with an SSRI.": (
        "血清素综合征风险。升高血清素的药物与 SSRI 叠加。",
        "血清素症候群風險。升高血清素的藥物與 SSRI 疊加。",
    ),
    "Serotonin syndrome risk. A serotonin-raising drug stacked with an SNRI.": (
        "血清素综合征风险。升高血清素的药物与 SNRI 叠加。",
        "血清素症候群風險。升高血清素的藥物與 SNRI 疊加。",
    ),
    "Serotonin syndrome risk. A serotonin-raising drug stacked with a tricyclic antidepressant.": (
        "血清素综合征风险。升高血清素的药物与三环类抗抑郁药叠加。",
        "血清素症候群風險。升高血清素的藥物與三環類抗憂鬱藥疊加。",
    ),
    # Alpha-2 agonists + beta-blockers
    "Heavy sedation with dangerously slow heart rate and breathing. Naloxone reverses the opioid component, not the alpha-2 agonist. Give rescue breaths and call emergency services even after naloxone.": (
        "强烈镇静，伴心率和呼吸危险性减慢。纳洛酮能逆转阿片，但无法逆转 alpha-2 的作用。即使用了纳洛酮，也要进行人工呼吸并呼叫求助。",
        "強烈鎮靜，伴心率和呼吸危險性減慢。納洛酮能逆轉鴉片，但無法逆轉 alpha-2 的作用。即使用了納洛酮，也要進行人工呼吸並呼叫求助。",
    ),
    "Compounded sedation and low blood pressure. Stronger drowsiness and dizziness.": (
        "镇静与低血压叠加。困倦和头晕加重。",
        "鎮靜與低血壓疊加。睏倦和頭暈加重。",
    ),
    "Additive sedation and low blood pressure. More drowsiness and dizziness.": (
        "镇静与低血压叠加。困倦和头晕增加。",
        "鎮靜與低血壓疊加。睏倦和頭暈增加。",
    ),
    "Tricyclics can antagonize the blood-pressure lowering of clonidine-like drugs, causing blood pressure to rise. This is primarily a clinical management concern rather than an acute overdose risk.": (
        "三环类抗抑郁药可能抵消可乐定类药物的降压作用，使血压升高。这更多是医疗问题，而非过量风险。",
        "三環類抗憂鬱藥可能抵消可樂定類藥物的降壓作用，使血壓升高。這更多是醫療問題，而非過量風險。",
    ),
    "Both can lower blood pressure and add to dizziness. You may feel faint, especially standing up.": (
        "两者都会降低血压并增加头晕。可能感到眩晕，尤其是起身时。",
        "兩者都會降低血壓並增加頭暈。可能感到眩暈，尤其是起身時。",
    ),
    # Tolerance tool
    "Tolerance": ("耐受性", "耐受性"),
    "Psychedelics (5-HT2A)": ("迷幻剂（5-HT2A）", "迷幻劑（5-HT2A）"),
    "Opioids (μ)": ("阿片类（μ）", "鴉片類（μ）"),
    "Stimulants (DAT/NET)": ("兴奋剂（DAT/NET）", "興奮劑（DAT/NET）"),
    "Serotonin releasers (SERT)": ("血清素释放剂（SERT）", "血清素釋放劑（SERT）"),
    "Dissociatives (NMDA)": ("解离剂（NMDA）", "解離劑（NMDA）"),
    "Cannabinoids (CB1)": ("大麻素（CB1）", "大麻素（CB1）"),
    "Adenosine (caffeine)": ("腺苷（咖啡因）", "腺苷（咖啡因）"),
    "Nicotinic (nAChR)": ("烟碱型（nAChR）", "菸鹼型（nAChR）"),
    "Nothing to show yet": ("暂无可显示内容", "暫無可顯示內容"),
    "~%lld months": ("~%lld 个月", "~%lld 個月"),
    "~%lld weeks": ("~%lld 周", "~%lld 週"),
    "~%lld days": ("~%lld 天", "~%lld 天"),
    "~%lld hours": ("~%lld 小时", "~%lld 小時"),
    # Tolerance tool and explainer. Friendly, second-person register
    # (a knowledgeable friend, not a textbook): 你, plain verbs, no academic 使/之/其, no cutesy particles.
    "Why stopping can feel like the opposite": (
        "为什么一停反而像反过来了",
        "為什麼一停反而像反過來了",
    ),
    "Within a session": (
        "同一场次之内",
        "同一場次之內",
    ),
    "Over days to weeks": ("几天到几周之间", "幾天到幾週之間"),
    "With heavy, prolonged use": ("长期大量使用之后", "長期大量使用之後"),
    "The cues alone can produce the opposite": (
        "光是信号就能引出反向效果",
        "光是訊號就能引出反向效果",
    ),
    "Some tolerance only develops if you experience the effect": (
        "有些耐受只有在你体验到那种效果时才会形成",
        "有些耐受只有在你體驗到那種效果時才會形成",
    ),
    "What this number does not include": ("这个数字没有包含的部分", "這個數字沒有包含的部分"),
    "Builds its own tolerance, and can also slow opioid tolerance when taken together.": (
        "自己会形成耐受，和阿片一起用时，还能减慢阿片耐受的形成。",
        "自己會形成耐受，和鴉片一起用時，還能減慢鴉片耐受的形成。",
    ),
    "Mostly fast receptor desensitization that recovers between uses rather than a lasting change.": (
        "主要是受体的快速脱敏，在两次使用之间就会恢复，而不是一种持久的变化。",
        "主要是受體的快速去敏感化，在兩次使用之間就會恢復，而不是一種持久的變化。",
    ),
    "Generic class-default kinetics at the lowest confidence.": (
        "采用通用的类别默认动力学，可信度最低。",
        "採用通用的類別預設動力學，可信度最低。",
    ),
    "deep": ("深层", "深層"),
    "Tachyphylaxis": ("快速耐受", "快速耐受"),
    "Deep": ("深层", "深層"),
    "none": ("无", "無"),
    "now": ("现在", "現在"),
    "high": ("高", "高"),
    "low": ("低", "低"),
    "%lldmo": ("%lld 个月", "%lld 個月"),
    "%lldwk": ("%lld 周", "%lld 週"),
    "%lldd": ("%lld 天", "%lld 天"),
    # Confidence tiers and body-weight UI
    "High confidence": ("高可信度", "高可信度"),
    "Medium confidence": ("中等可信度", "中等可信度"),
    # Metabolic-modulation banner: how strongly the modulator moves the enzyme
    "Weak effect": ("作用弱", "作用弱"),
    "Moderate effect": ("作用中等", "作用中等"),
    "Strong effect": ("作用强", "作用強"),
    "Low confidence": ("低可信度", "低可信度"),
    "Unverified": ("未核实", "未核實"),
    "Source": ("来源", "來源"),
    "Apple Health": ("Apple 健康", "Apple 健康"),
    "Open Settings": ("打开设置", "開啟設定"),
    "Apple Health isn't available on this device.": (
        "此设备不支持 Apple 健康。",
        "此裝置不支援 Apple 健康。",
    ),
    "kg": ("kg", "kg"),
    # Bottom-accessory "Log a dose" button
    "Log a dose": ("记录剂量", "記錄劑量"),
    # Cake (PsychonautWiki 🍰 April-Fools entry) — emoji off the title, joke in detail
    # Substance detail: merged dose/duration card, Show All effects, Erowid as its
    # own group, two-column Info/Chemistry grids, merged Sources.
    "Dose & Duration": ("剂量与时长", "劑量與時長"),
    # FreeOD Wiki overview section (locale-first Chinese substance descriptions).
    "Overview": ("概述", "概述"),
    "Machine-translated from FreeOD Wiki": ("由 FreeOD Wiki 机器翻译", "由 FreeOD Wiki 機器翻譯"),
    "Read more": ("展开", "展開"),
    "Read less": ("收起", "收起"),
    "+%lld more": ("还有 %lld 项", "還有 %lld 項"),
    "Show All": ("查看全部", "查看全部"),
    "Default route": ("默认途径", "預設途徑"),
    "PubChem CID": ("PubChem CID", "PubChem CID"),
    # Substance detail: merged effects, folded chemistry, copyable fields
    "Search experiences on Erowid": ("在 Erowid 上搜索体验报告", "在 Erowid 上搜尋體驗報告"),
    # PsychonautWiki effect categories (dynamic LocalizedStringKey — not auto-extracted)
    "Physical": ("身体", "身體"),
    "Cognitive": ("认知", "認知"),
    "Visual": ("视觉", "視覺"),
    "Auditory": ("听觉", "聽覺"),
    "Tactile": ("触觉", "觸覺"),
    "Multisensory": ("多重感官", "多重感官"),
    "Sensory": ("感官", "感官"),
    "Smell and taste": ("嗅觉与味觉", "嗅覺與味覺"),
    "Transpersonal": ("超个人", "超個人"),
    "Disconnective": ("解离", "解離"),
    # Databases (sources and references)
    # RC taxonomy, the Other bucket, the limited-data badge
    "Other / Miscellaneous": ("其他 / 杂项", "其他 / 雜項"),
    "Limited data": ("数据有限", "資料有限"),
    # Library: family cards, taxonomy names, sub-class blurbs
    "Stimulants": ("兴奋剂", "興奮劑"),
    "Empathogens": ("共情剂", "共情劑"),
    "Hallucinogens": ("致幻剂", "致幻劑"),
    "Cannabinoids": ("大麻素", "大麻素"),
    "Opioids": (
        "阿片类",
        "鴉片類",
    ),
    "Sedatives & Depressants": ("镇静与抑制剂", "鎮靜與抑制劑"),
    "Peptides": ("肽类", "肽類"),
    "Mind & Cognition": ("精神与认知", "精神與認知"),
    "Pharmaceuticals": ("药品", "藥品"),
    "Supplements": (
        "膳食补充剂",
        "膳食補充劑",
    ),
    "Research Chemicals": ("研究化学品", "研究化學品"),
    "Sedative-Hypnotic": ("镇静催眠药", "鎮靜催眠藥"),
    "Serotonergic: LSD, psilocybin, mescaline.": (
        "血清素能：LSD、裸盖菇素、麦司卡林。",
        "血清素能：LSD、裸蓋菇素、麥司卡林。",
    ),
    "NMDA antagonists: ketamine, DXM, PCP.": (
        "NMDA 拮抗剂：氯胺酮、右美沙芬、苯环利定。",
        "NMDA 拮抗劑：愷他命、右美沙芬、苯環利定。",
    ),
    "Anticholinergic: DPH, datura, Benadryl.": (
        "抗胆碱能：苯海拉明、曼陀罗、Benadryl。",
        "抗膽鹼能：苯海拉明、曼陀羅、Benadryl。",
    ),
    "GABA-A modulators: diazepam, alprazolam.": (
        "GABA-A 调节剂：地西泮、阿普唑仑。",
        "GABA-A 調節劑：地西泮、阿普唑侖。",
    ),
    "Barbiturates, sedative-hypnotics, and Z-drugs.": (
        "巴比妥类、镇静催眠药与 Z 类药物。",
        "巴比妥類、鎮靜催眠藥與 Z 類藥物。",
    ),
    "SSRIs, SNRIs, and MAOIs.": ("SSRI、SNRI 与 MAOI。", "SSRI、SNRI 與 MAOI。"),
    "Dopamine antagonists: quetiapine, risperidone.": (
        "多巴胺拮抗剂：喹硫平、利培酮。",
        "多巴胺拮抗劑：喹硫平、利培酮。",
    ),
    "Racetams, choline, and cognitive aids.": (
        "拉西坦类、胆碱与认知辅助剂。",
        "拉西坦類、膽鹼與認知輔助劑。",
    ),
    "AMPA-receptor positive modulators.": ("AMPA 受体正向调节剂。", "AMPA 受體正向調節劑。"),
    "Wakefulness: modafinil, armodafinil.": (
        "促清醒：莫达非尼、阿莫达非尼。",
        "促清醒：莫達非尼、阿莫達非尼。",
    ),
    "Allergy and sleep antihistamines.": (
        "抗过敏与助眠抗组胺药。",
        "抗過敏與助眠抗組織胺藥。",
    ),
    "Blood pressure, heart, and cholesterol.": ("血压、心脏与胆固醇。", "血壓、心臟與膽固醇。"),
    "Antibiotics, antivirals, and antifungals.": (
        "抗生素、抗病毒与抗真菌药。",
        "抗生素、抗病毒與抗真菌藥。",
    ),
    "Acid, nausea, and gut motility.": ("胃酸、恶心与胃肠动力。", "胃酸、噁心與胃腸動力。"),
    "Hormones, thyroid, and metabolic drugs.": (
        "激素、甲状腺与代谢药物。",
        "荷爾蒙、甲狀腺與代謝藥物。",
    ),
    "Immune modulators and steroids.": ("免疫调节剂与类固醇。", "免疫調節劑與類固醇。"),
    "Seizure and mood-stabilizing drugs.": (
        "抗癫痫与情绪稳定药物。",
        "抗癲癇與情緒穩定藥物。",
    ),
    "Highest overdose risk": ("过量风险最高", "過量風險最高"),
    # Quick-log dose tray (staging, shared When/Tags/Location, inline editor)
    "%lld min ago": ("%lld 分钟前", "%lld 分鐘前"),
    "Pick date & time…": ("选择日期和时间…", "選擇日期和時間…"),
    "Remove": ("移除", "移除"),
    "When": ("时间", "時間"),
    "Add note…": ("添加备注…", "新增備註…"),
    "Collapse": ("收起", "收合"),
    "Collapses the editor": ("收起编辑器", "收合編輯器"),
    "Expands the editor": ("展开编辑器", "展開編輯器"),
    "Log %@ %@ of %@": ("记录 %3$@ %1$@ %2$@", "記錄 %3$@ %1$@ %2$@"),
    "Log %@ of %@": ("记录 %2$@ %1$@", "記錄 %2$@ %1$@"),
    # Journal state card
    "Active Now": ("当前活跃", "目前活躍"),
    # My Meds rows and Active Now → session
    "Opens this session.": (
        "打开这个场次。",
        "開啟這個場次。",
    ),
    "Opens this med": ("打开此用药", "開啟此用藥"),
    "%@ details": ("%@ 详情", "%@ 詳情"),
    # Quick-log VoiceOver labels
    "Active dose": ("活性剂量", "活性劑量"),
    "Custom dose of %@": ("自定 %@ 剂量", "自訂 %@ 劑量"),
    "Staged %@": ("已暂存 %@", "已暫存 %@"),
    "%lld staged": ("已暂存 %lld", "已暫存 %lld"),
    "Decrease amount": ("减少剂量", "減少劑量"),
    "Increase amount": ("增加剂量", "增加劑量"),
    "Dose unit": ("剂量单位", "劑量單位"),
    "Salt form": ("盐形式", "鹽形式"),
    "Isomer": ("异构体", "異構體"),
    "^[%lld item](inflect: true), all logged today": (
        "%lld 项，今天已全部记录",
        "%lld 項，今天已全部記錄",
    ),
    "^[%lld tag](inflect: true)": ("%lld 个标签", "%lld 個標籤"),
    "Reminder on": ("提醒已开启", "提醒已開啟"),
    # VoiceOver labels: Journal / Library / Tools / Insights / Settings
    "%@ in %@ at %lld percent": ("%@ 处于%@，%lld%%", "%@ 處於%@，%lld%%"),
    "%@ at %lld percent": ("%@ %lld%%", "%@ %lld%%"),
    "Dose level": ("剂量级别", "劑量級別"),
    "%@ range, %@": ("%@ 范围，%@", "%@ 範圍，%@"),
    "Session options": (
        "场次选项",
        "場次選項",
    ),
    "Moving here will ask for a new time": (
        "移到此处将要求输入新时间",
        "移到此處將要求輸入新時間",
    ),
    "Edits the note": ("编辑备注", "編輯備註"),
    "Previous month": ("上个月", "上個月"),
    "Next month": ("下个月", "下個月"),
    "%@, Today": ("%@，今天", "%@，今天"),
    "Opens in Maps": ("在地图中打开", "在地圖中開啟"),
    "Step %lld of %lld": ("第 %lld 步，共 %lld 步", "第 %lld 步，共 %lld 步"),
    "Page %lld of %lld": ("第 %lld 页，共 %lld 页", "第 %lld 頁，共 %lld 頁"),
    "Locating…": ("定位中…", "定位中…"),
    "Concentration over time": ("浓度随时间变化", "濃度隨時間變化"),
    "Recovery by mechanism": ("按机制的恢复", "按機制的恢復"),
    "morning": ("上午", "上午"),
    "afternoon": ("下午", "下午"),
    "evening": ("傍晚", "傍晚"),
    "night": ("夜间", "夜間"),
    "%lld doses plotted; the largest reaches about %@× the total exposure of one reference dose.": (
        "已绘制 %lld 个剂量；最大者约达单次参考剂量总暴露量的 %@ 倍。",
        "已繪製 %lld 個劑量；最大者約達單次參考劑量總暴露量的 %@ 倍。",
    ),
    "%@ and %@ over time; both active from %@ to %@.": (
        "%@ 与 %@ 随时间变化；两者均在 %@ 至 %@ 期间具活性。",
        "%@ 與 %@ 隨時間變化；兩者均在 %@ 至 %@ 期間具活性。",
    ),
    "Now %@; peaked %@ about %@ after the first dose": (
        "当前 %1$@；在首次剂量后约 %3$@ 达到峰值 %2$@",
        "目前 %1$@；在首次劑量後約 %3$@ 達到峰值 %2$@",
    ),
    "Now %@; expected to peak %@ about %@ after the first dose": (
        "当前 %1$@；预计在首次剂量后约 %3$@ 达到峰值 %2$@",
        "目前 %1$@；預計在首次劑量後約 %3$@ 達到峰值 %2$@",
    ),
    "View citation": ("查看引用", "查看引用"),
    "Binding strength": ("结合强度", "結合強度"),
    "%lld of 3": ("%lld / 3", "%lld / 3"),
    "%lld nM": ("%lld nM", "%lld nM"),
    "Enantiomer potency": ("对映体效价", "對映體效價"),
    "About this section": ("关于此部分", "關於此部分"),
    # Quick-log morphing dock and Daily routine card
    "≈%@ %@ active · %@ ago · %@ left": (
        "体内约 %1$@ %2$@ · %3$@前 · 剩 %4$@",
        "體內約 %1$@ %2$@ · %3$@前 · 剩 %4$@",
    ),
    "≈%@ %@ active · %@ ago": ("体内约 %1$@ %2$@ · %3$@前", "體內約 %1$@ %2$@ · %3$@前"),
    "Create custom substance": ("创建自定义物质", "建立自訂物質"),
    # Combination products (custom-substance editor, quick-log search, journal).
    "Combination": ("复方", "複方"),
    "Components": ("成分", "成分"),
    "Component": ("成分", "成分"),
    "Add Component": ("添加成分", "新增成分"),
    "Amount per %@": ("每%@的用量", "每%@的用量"),
    "per %@": ("每%@", "每%@"),
    "%@ · per %@": ("%@ · 每%@", "%@ · 每%@"),
    "Part of %@": ("%@ 的一部分", "%@ 的一部分"),
    # Liquid combination products, logged by volume.
    "Volume of %@": ("%@ 的容量", "%@ 的容量"),
    "Part of %@ · %@ mL": ("%@ 的一部分 · %@ mL", "%@ 的一部分 · %@ mL"),
    # Products made in Add a Med: compounded or liquid.
    "Pills": ("药片", "藥片"),
    "Tablets": ("片剂", "錠劑"),
    "Capsules": ("胶囊", "膠囊"),
    "%lld pill": ("%lld 片", "%lld 片"),
    "%lld pills": ("%lld 片", "%lld 片"),
    "%lld tablet": ("%lld 片", "%lld 錠"),
    "%lld tablets": ("%lld 片", "%lld 錠"),
    "%lld capsule": ("%lld 粒", "%lld 粒"),
    "%lld capsules": ("%lld 粒", "%lld 粒"),
    "per pill": ("每片", "每片"),
    "per tablet": ("每片", "每錠"),
    "per capsule": ("每粒", "每粒"),
    "per mL": ("每毫升", "每毫升"),
    "Amount per pill": ("每片的用量", "每片的用量"),
    "Amount per tablet": ("每片的用量", "每錠的用量"),
    "Amount per capsule": ("每粒的用量", "每粒的用量"),
    "Amount per mL": ("每毫升的用量", "每毫升的用量"),
    "Product": ("制剂", "製劑"),
    "Each component's amount is per mL, and logging it asks for the volume you took.": (
        "每种成分的含量按每毫升计，记录时会请你填写服用的容量。",
        "每種成分的含量按每毫升計，記錄時會請你填寫服用的容量。",
    ),
    "Each component's amount is per unit.": (
        "每种成分的含量按每单位计。",
        "每種成分的含量按每單位計。",
    ),
    "Choose Substance": ("选择物质", "選擇物質"),
    "%@ solution": ("%@ 溶液", "%@ 溶液"),
    "Checked off by logging this product.": ("记录这个制剂即算完成。", "記錄這個製劑即算完成。"),
    "Edit Product": ("编辑制剂", "編輯製劑"),
    "Name Taken": ("名称已被使用", "名稱已被使用"),
    "Single compound": ("单一成分", "單一成分"),
    "Compounded": ("复方", "複方"),
    "Solid": ("固体", "固體"),
    "Your Products": ("你的制剂", "你的製劑"),
    "Adds it to My Meds": ("将其添加到我的用药", "將其加入我的用藥"),
    "Find a Place…": ("查找地点…", "尋找地點…"),
    "Location access is off": ("定位权限已关闭", "定位權限已關閉"),
    "Turn on location access in Settings to use your current location.": (
        "请在设置中开启定位权限，以使用你的当前位置。",
        "請在設定中開啟定位權限，以使用你的目前位置。",
    ),
    "Location: %@": ("位置：%@", "位置：%@"),
    "Dose time: %@": ("剂量时间：%@", "劑量時間：%@"),
    "Recents": ("最近", "最近"),
    # Routines (Routine = 日常, the established term)
    "Remind Me": ("提醒我", "提醒我"),
    "Clear search": ("清除搜索", "清除搜尋"),
    "Common %@–%@ %@": ("中等 %1$@–%2$@ %3$@", "中等 %1$@–%2$@ %3$@"),
    # Settings: progressive disclosure
    "Notifications": ("通知", "通知"),
    "Data": ("数据", "資料"),
    "No Substance Colors": ("暂无物质配色", "暫無物質配色"),
    "Colors appear here after you log your first entry. Tap one to change it.": (
        "添加第一条记录后，配色会显示在这里。轻点即可更改。",
        "新增第一筆記錄後，配色會顯示在這裡。點一下即可變更。",
    ),
    # Session model — Journal grouping, detail, overrides, widget
    "Yesterday": ("昨天", "昨天"),
    "Medications": ("用药", "用藥"),
    "Session": (
        "场次",
        "場次",
    ),
    "No active session": (
        "暂无进行中的场次",
        "暫無進行中的場次",
    ),
    "No Sessions": (
        "暂无场次",
        "暫無場次",
    ),
    "Move to Session…": (
        "移至其他场次…",
        "移至其他場次…",
    ),
    "Move %@": ("移动 %@", "移動 %@"),
    "New Session": (
        "新建场次",
        "新增場次",
    ),
    "Move To": ("移至", "移至"),
    "This is the only session.": (
        "这是唯一的场次。",
        "這是唯一的場次。",
    ),
    "Move": ("移动", "移動"),
    "Set Time": ("设置时间", "設定時間"),
    "Location": ("位置", "位置"),
    "Current Location": ("当前位置", "目前位置"),
    "Results": ("搜索结果", "搜尋結果"),
    "Add Location": ("添加位置", "新增位置"),
    "Change Location": ("更改位置", "變更位置"),
    "Remove location": ("移除位置", "移除位置"),
    "Search for a place or address": ("搜索地点或地址", "搜尋地點或地址"),
    "Location access is off. Turn it on in Settings to use your current location.": (
        "位置访问已关闭。请在“设置”中开启以使用当前位置。",
        "位置存取已關閉。請在「設定」中開啟以使用目前位置。",
    ),
    "Piru Backup": ("Piru 备份", "Piru 備份"),
    "A complete backup you can restore into Piru": (
        "可恢复到 Piru 的完整备份",
        "可還原至 Piru 的完整備份",
    ),
    "PsychonautWiki Format": ("PsychonautWiki 格式", "PsychonautWiki 格式"),
    "For importing into the PsychonautWiki app": (
        "用于导入 PsychonautWiki 应用",
        "用於匯入 PsychonautWiki 應用程式",
    ),
    "iCloud Backup": ("iCloud 备份", "iCloud 備份"),
    "Encrypted Backup…": ("加密备份…", "加密備份…"),
    "Passphrase-protected. Save or send it anywhere": (
        "由口令保护。可保存或发送到任何地方",
        "由通行碼保護。可儲存或傳送到任何地方",
    ),
    "Import Failed": ("导入失败", "匯入失敗"),
    "Import Complete": ("导入完成", "匯入完成"),
    "Your data was imported.": ("你的数据已导入。", "你的資料已匯入。"),
    "The file is missing a required field: %@.": (
        "文件缺少必需字段：%@。",
        "檔案缺少必要欄位：%@。",
    ),
    "The file has an empty value for a required field: %@.": (
        "文件的必需字段为空值：%@。",
        "檔案的必要欄位為空值：%@。",
    ),
    "The file isn't valid JSON.": ("文件不是有效的 JSON。", "檔案不是有效的 JSON。"),
    "The file has an unexpected value at: %@.": (
        "文件在此处包含意外的值：%@。",
        "檔案在此處包含非預期的值：%@。",
    ),
    "Delete Failed": ("删除失败", "刪除失敗"),
    # Data storage & recovery (DataStorageView, store-recovery + diagnostics UI)
    "%lld records": ("%lld 条记录", "%lld 筆記錄"),
    "Auto-recovered Data": ("自动恢复的数据", "自動還原的資料"),
    "Before a Restore": ("恢复前", "還原前"),
    "Before an Update": ("更新前", "更新前"),
    "Before You Deleted Everything": ("删除全部数据前", "刪除全部資料前"),
    "Couldn't Prepare Logs": ("无法准备日志", "無法準備記錄檔"),
    "Couldn't prepare the diagnostics file.": ("无法准备诊断文件。", "無法準備診斷檔案。"),
    "Custom Colors": ("自定义颜色", "自訂顏色"),
    "Daily Medications": ("每日用药", "每日用藥"),
    "Export…": ("导出…", "匯出…"),
    "Generated by Piru · piruapp.com": (
        "由 Piru 生成 · piruapp.com",
        "由 Piru 產生 · piruapp.com",
    ),
    "Quick-Log Shortcuts": (
        "快捷记录快捷项",
        "快捷記錄快捷項目",
    ),
    "Recovered Data": ("恢复的数据", "還原的資料"),
    "Restore This Copy?": ("恢复此副本？", "還原此副本？"),
    "Restored": ("已恢复", "已還原"),
    "Saved Copy": ("已保存的副本", "已儲存的副本"),
    "Send Logs to Developer": ("向开发者发送日志", "傳送記錄檔給開發者"),
    "Sessions": (
        "场次",
        "場次",
    ),
    "Summary": ("摘要", "摘要"),
    "unknown date": ("未知日期", "未知日期"),
    "unreadable": ("无法读取", "無法讀取"),
    "Your Data Is Safe": ("你的数据是安全的", "你的資料是安全的"),
    "Rename Session": (
        "重命名场次",
        "重新命名場次",
    ),
    "Session title": (
        "场次标题",
        "場次標題",
    ),
    "Add Title": ("添加标题", "新增標題"),
    "Rename": ("重命名", "重新命名"),
    "Add Note": ("添加备注", "新增備註"),
    "Edit Note": ("编辑备注", "編輯備註"),
    "Delete Note": ("删除备注", "刪除備註"),
    "Merge with Previous": ("与上一段合并", "與上一段合併"),
    "Note": ("备注", "備註"),
    "Split Session Here": (
        "在此拆分场次",
        "在此拆分場次",
    ),
    "Split at Longest Break (%@)": ("在最长间隔处拆分（%@）", "在最長間隔處拆分（%@）"),
    "No substances logged in this session.": (
        "本场没有记录任何物质。",
        "本場沒有記錄任何物質。",
    ),
    "Current Session": (
        "当前场次",
        "目前場次",
    ),
    # Substance detail — consolidated dose/duration card + share
    "Release Window": (
        "释放时间窗",
        "釋放時間窗",
    ),
    "Share drug info": ("分享药物信息", "分享藥物資訊"),
    "Move to Front": ("移到最前", "移到最前"),
    "Move to Back": ("移到最后", "移到最後"),
    "Remove from Quick Log": (
        "从快捷记录中移除",
        "從快捷記錄中移除",
    ),
    "Expand Session Graph": (
        "展开场次图表",
        "展開場次圖表",
    ),
    # Categories (SubstanceCategory)
    "Stimulant": ("兴奋剂", "興奮劑"),
    "Psychedelic": (
        "迷幻剂",
        "迷幻劑",
    ),
    "Dissociative": ("解离剂", "解離劑"),
    "Dysdelic": ("暗幻剂", "暗幻劑"),
    "Opioid": (
        "阿片类",
        "鴉片類",
    ),
    "Benzodiazepine": (
        "苯二氮䓬类",
        "苯二氮平類",
    ),
    "GABAergic": ("GABA 类", "GABA 類"),
    "Empathogen": ("共情剂", "共情劑"),
    "Cannabinoid": ("大麻素", "大麻素"),
    "Nootropic": (
        "益智药",
        "益智藥",
    ),
    "AMPAkine": ("安帕金", "安帕金"),
    "Eugeroic": ("促醒剂", "促醒劑"),
    "Depressant": ("抑制剂", "抑制劑"),
    "Orexin Antagonist": ("食欲素拮抗剂", "食慾素拮抗劑"),
    "Alcohol compounds psychomotor and memory impairment with dual orexin receptor antagonists (and raises lemborexant blood levels), increasing next-day drowsiness and unsteadiness. Prescribing labels advise avoiding alcohol.": (
        "酒精会在这类安眠药之上叠加精神运动和记忆损害（并会升高莱博雷生的血药浓度）。次日昏沉和站立不稳会更明显。药品说明书建议服用期间不要饮酒。",
        "酒精會在這類安眠藥之上疊加精神運動和記憶損害（並會升高萊博雷生的血中濃度）。隔日昏沉和站立不穩會更明顯。藥品仿單建議服用期間不要飲酒。",
    ),
    "Antidepressant": (
        "抗抑郁药",
        "抗憂鬱藥",
    ),
    "Antipsychotic": ("抗精神病药", "抗精神病藥"),
    "Analgesic": ("镇痛药", "鎮痛藥"),
    "Antihistamine": (
        "抗组胺药",
        "抗組織胺藥",
    ),
    "Cardiovascular": ("心血管药", "心血管藥"),
    "Antimicrobial": ("抗菌药", "抗菌藥"),
    "Gastrointestinal": ("胃肠药", "胃腸藥"),
    "Respiratory": ("呼吸系统药", "呼吸系統藥"),
    "Endocrine": ("内分泌药", "內分泌藥"),
    "Immunological": ("免疫药", "免疫藥"),
    "Supplement": (
        "膳食补充剂",
        "膳食補充劑",
    ),
    "Peptide": ("肽类", "肽類"),
    "Anticonvulsant": (
        "抗惊厥药",
        "抗痙攣藥",
    ),
    "Other": ("其他", "其他"),
    # Routes of administration
    "Oral": ("口服", "口服"),
    "Sublingual": ("舌下", "舌下"),
    "Buccal": ("颊黏膜", "頰黏膜"),
    "Insufflation": ("鼻吸", "鼻吸"),
    "Inhalation": ("吸入", "吸入"),
    "Intravenous": ("静脉注射", "靜脈注射"),
    "Intramuscular": ("肌肉注射", "肌肉注射"),
    "Subcutaneous": ("皮下注射", "皮下注射"),
    "Transdermal": ("透皮", "經皮"),
    "Rectal": ("直肠给药", "直腸給藥"),
    # Dose levels
    "Sub-threshold": ("阈下", "閾下"),
    "Threshold": ("阈值", "閾值"),
    "Light": (
        "轻微",
        "輕微",
    ),
    "Common": (
        "中等",
        "中等",
    ),
    "Strong": (
        "强烈",
        "強烈",
    ),
    "Heavy": ("大剂量", "大劑量"),
    # Binding actions (BindingAction)
    "Agonist": (
        "激动剂",
        "促效劑",
    ),
    "Partial Agonist": (
        "部分激动剂",
        "部分促效劑",
    ),
    "Antagonist": ("拮抗剂", "拮抗劑"),
    "Inverse Agonist": (
        "反向激动剂",
        "反向促效劑",
    ),
    "PAM": (
        "正向变构调节剂（PAM）",
        "正向變構調節劑（PAM）",
    ),
    "NAM": (
        "负向变构调节剂（NAM）",
        "負向變構調節劑（NAM）",
    ),
    "Reuptake Inhibitor": ("再摄取抑制剂", "再攝取抑制劑"),
    "Releasing Agent": ("释放剂", "釋放劑"),
    "Enzyme Inhibitor": ("酶抑制剂", "酶抑制劑"),
    "Channel Blocker": ("通道阻滞剂", "通道阻滯劑"),
    "Modulator": ("调节剂", "調節劑"),
    # Phases
    "Onset": ("起效", "起效"),
    "Come-up": ("上升期", "上升期"),
    "Peak": (
        "高峰期",
        "高峰期",
    ),
    "Offset": (
        "消退期",
        "消退期",
    ),
    "Afterglow": ("余韵", "餘韻"),
    "Total": ("总计", "總計"),
    "~%@ hours": ("约 %@ 小时", "約 %@ 小時"),
    "~%@ – %@ hours": ("约 %1$@ – %2$@ 小时", "約 %1$@ – %2$@ 小時"),
    "~%lld minutes": ("约 %lld 分钟", "約 %lld 分鐘"),
    "~%lld – %lld minutes": ("约 %1$lld – %2$lld 分钟", "約 %1$lld – %2$lld 分鐘"),
    "%@ – %@ hours": ("%1$@ – %2$@ 小时", "%1$@ – %2$@ 小時"),
    "%lld – %lld minutes": ("%1$lld – %2$lld 分钟", "%1$lld – %2$lld 分鐘"),
    "≈%@ hours": ("≈%@ 小时", "≈%@ 小時"),
    "≈%lld minutes": ("≈%lld 分钟", "≈%lld 分鐘"),
    "Reference onset for this route: about %lld minutes.": (
        "该途径的参考起效时间：约 %lld 分钟。",
        "該途徑的參考起效時間：約 %lld 分鐘。",
    ),
    # Frequencies
    "Left abdomen": ("腹部左侧", "腹部左側"),
    "Right abdomen": ("腹部右侧", "腹部右側"),
    "Left thigh": ("左大腿", "左大腿"),
    "Right thigh": ("右大腿", "右大腿"),
    "Left glute": ("左臀", "左臀"),
    "Right glute": ("右臀", "右臀"),
    "Left hip (ventrogluteal)": ("左髋（臀中肌）", "左髖（臀中肌）"),
    "Right hip (ventrogluteal)": ("右髋（臀中肌）", "右髖（臀中肌）"),
    "Left arm": ("左臂", "左臂"),
    "Right arm": ("右臂", "右臂"),
    "Site": ("部位", "部位"),
    "No Site": ("不记录部位", "不記錄部位"),
    "Injection site": ("注射部位", "注射部位"),
    "Injection Site": ("注射部位", "注射部位"),
    "Injection site: %@": ("注射部位：%@", "注射部位：%@"),
    "Time to log %@: %@. Next: %@.": (
        "该记录 %1$@ 了：%2$@。下一个部位：%3$@。",
        "該記錄 %1$@ 了：%2$@。下一個部位：%3$@。",
    ),
    "Custom interval": ("自定义间隔", "自訂間隔"),
    "Every %lld days": ("每 %lld 天", "每 %lld 天"),
    "Daily": ("每日", "每日"),
    "Every other day": ("隔日", "隔日"),
    "Weekly": ("每周", "每週"),
    "Every 2 weeks": ("每两周", "每兩週"),
    "Monthly": ("每月", "每月"),
    "Specific days": ("指定日期", "指定日期"),
    "Every 2 days": ("每两天", "每兩天"),
    "Custom days": (
        "自定日期",
        "自訂日期",
    ),
    # Navigation / Tabs
    "Journal": (
        "日记",
        "日記",
    ),
    "Library": ("物质库", "物質庫"),
    "Tools": ("工具", "工具"),
    "Insights": ("洞察", "洞察"),
    "Settings": ("设置", "設定"),
    "Calculator": ("计算器", "計算器"),
    "Get Help": (
        "获取帮助",
        "取得協助",
    ),
    # Quick-log native dock sheet
    "Cancel search": ("取消搜索", "取消搜尋"),
    "Edit Drinks…": ("编辑饮品…", "編輯飲品…"),
    "Drinks": ("饮品", "飲品"),
    "New Drink": ("新增饮品", "新增飲品"),
    "Edit Drink": ("编辑饮品", "編輯飲品"),
    "Edit routines and favorites": ("编辑日常与收藏", "編輯日常與收藏"),
    "Collapsed": ("已收起", "已收合"),
    "Expanded": ("已展开", "已展開"),
    "Needs an amount": ("需要填写剂量", "需要填寫劑量"),
    "Search": ("搜索", "搜尋"),
    # Search (landing, class grid, journal→library fallback)
    "Recently Searched": ("最近搜索", "最近搜尋"),
    "Search Library instead": ("改为搜索物质库", "改為搜尋物質庫"),
    "Help & Safety": ("帮助与安全", "協助與安全"),
    "Crisis resources, safety basics, and what's active right now.": (
        "危机求助资源、安全基础知识，以及当前活跃的物质。",
        "危機求助資源、安全基礎知識，以及目前活躍的物質。",
    ),
    "Clear": ("清除", "清除"),
    # Common UI actions
    "Add": ("添加", "新增"),
    "Add Preset": ("添加预设", "新增預設"),
    "That preset already exists.": ("该预设已存在。", "該預設已存在。"),
    "Choose at least one minute.": ("请至少选择一分钟。", "請至少選擇一分鐘。"),
    "Adds “%@”.": ("添加“%@”。", "新增「%@」。"),
    "%lld h": ("%lld 小时", "%lld 小時"),
    "Minutes": ("分钟", "分鐘"),
    "Cancel": ("取消", "取消"),
    "Save": ("保存", "儲存"),
    "Delete": ("删除", "刪除"),
    "Edit": ("编辑", "編輯"),
    "OK": ("好", "好"),
    "Done": ("完成", "完成"),
    "Skip": ("跳过", "跳過"),
    "Change": ("更改", "變更"),
    "Copy": ("复制", "複製"),
    "Copied": ("已复制", "已複製"),
    "Filter": ("筛选", "篩選"),
    "Jump to Date": ("跳转到日期", "跳轉到日期"),
    "Adjust Time": ("调整时间", "調整時間"),
    # Timeline graph + journal tag filter
    # Settings sections
    "Timeline": ("时间轴", "時間軸"),
    "Day Starts At": ("一天起始时间", "一天起始時間"),
    "Sources": ("数据来源", "資料來源"),
    "Delete Everything": ("删除所有数据", "刪除所有資料"),
    "Custom Substances": ("自定义物质", "自訂物質"),
    "Substance Colors": ("物质颜色", "物質顏色"),
    "Interaction Alerts": ("相互作用警报", "相互作用警示"),
    # Common labels
    "Substance": ("物质", "物質"),
    "Substance name": ("物质名称", "物質名稱"),
    "Dose": ("剂量", "劑量"),
    "Dosage": ("剂量", "劑量"),
    "Amount": ("剂量", "劑量"),
    "Unit": ("单位", "單位"),
    "Route": ("给药途径", "給藥途徑"),
    "Removes this filter.": ("移除此筛选条件。", "移除此篩選條件。"),
    "Form": ("形态", "形態"),
    "≈ %@ %@ elemental": ("≈ %@ %@ 元素含量", "≈ %@ %@ 元素含量"),
    "%lld%% elemental": ("%lld%% 元素含量", "%lld%% 元素含量"),
    "<1% elemental": ("<1% 元素含量", "<1% 元素含量"),
    "Default Route": ("默认途径", "預設途徑"),
    "Category": ("类别", "類別"),
    "Frequency": ("频次", "頻次"),
    "Notes": ("备注", "備註"),
    "Tags": ("标签", "標籤"),
    "Name": ("名称", "名稱"),
    "Color": ("颜色", "顏色"),
    "Time": ("时间", "時間"),
    "Date": ("日期", "日期"),
    "Date & Time": ("日期与时间", "日期與時間"),
    "Time Range": ("时间范围", "時間範圍"),
    "Time Taken": ("服用时间", "服用時間"),
    "Period": ("时段", "時段"),
    "Hours": ("小时", "小時"),
    "hours": ("小时", "小時"),
    "Days": ("天", "天"),
    "Mode": ("模式", "模式"),
    "Active": ("活跃", "活躍"),
    "Recent": ("最近", "最近"),
    "Count": ("数量", "數量"),
    "Now": ("现在", "現在"),
    "All": ("全部", "全部"),
    "None": ("无", "無"),
    "Custom": ("自定义", "自訂"),
    "Classification": ("分类", "分類"),
    "Safety": ("安全性", "安全性"),
    "From": ("从", "從"),
    "To": ("到", "到"),
    "min": ("最小", "最小"),
    "max": ("最大", "最大"),
    # Onboarding
    # Loading states
    # Empty states
    "No Results": ("无结果", "無結果"),
    "No Entries": ("无记录", "無記錄"),
    "No Logged Entries": ("暂无已记录内容", "尚無已記錄內容"),
    "No Previous Substances": ("无历史物质", "無歷史物質"),
    "No data": ("无数据", "無資料"),
    "Try a different search term.": ("尝试其他搜索词。", "嘗試其他搜尋詞。"),
    "Try adjusting your filters.": ("尝试调整筛选条件。", "嘗試調整篩選條件。"),
    "Tap + to log your first entry.": ("轻点 + 添加第一条记录。", "點一下 + 新增第一筆記錄。"),
    "Search for a substance to log your first entry.": (
        "搜索一个物质开始第一次记录。",
        "搜尋一個物質開始第一次記錄。",
    ),
    "Log some entries to see usage stats.": (
        "添加一些记录即可查看使用统计。",
        "新增一些記錄即可查看使用統計。",
    ),
    # Quick Log
    "Quick Log": ("快捷记录", "快捷記錄"),
    "Log Anyway": ("仍要记录", "仍要記錄"),
    "Favorite": ("收藏", "收藏"),
    "Unfavorite": ("取消收藏", "取消收藏"),
    "Favorites": ("收藏", "收藏"),
    "Toggle off any you don't want to log today": (
        "关闭今天不需要记录的项目",
        "關閉今天不需要記錄的項目",
    ),
    # Entries
    "Delete Entry": ("删除记录", "刪除記錄"),
    "Delete this entry?": ("删除这条记录？", "刪除這筆記錄？"),
    "Show all %lld entries": ("显示全部 %lld 条记录", "顯示全部 %lld 筆記錄"),
    "Entries per day": ("每日记录数", "每日記錄數"),
    # Profile & Disclosure Tier
    # Mechanistic effect lenses + readouts.
    "Feeling": ("感受", "感受"),
    "Energy": ("精力", "精力"),
    "Euphoric": ("欣快", "欣快"),
    "Good": ("良好", "良好"),
    "Level": ("平稳", "平穩"),
    "Wired": ("亢奋", "亢奮"),
    "Driven": ("起劲", "起勁"),
    "Flat": ("平淡", "平淡"),
    "Sedated": ("镇静", "鎮靜"),
    "Craving": ("渴望", "渴望"),
    "Low": ("低", "低"),
    "Expand Graph": ("展开图表", "展開圖表"),
    "Shrink Graph": ("收起图表", "收起圖表"),
    "bpm": ("次/分", "次/分"),
    "Tags: %@": ("标签：%@", "標籤：%@"),
    # Database & Settings
    "Substance Database": ("物质数据库", "物質資料庫"),
    # Prescriptions / Daily Doses
    "Current Medications": ("目前用药", "目前用藥"),
    "Reminders": ("提醒", "提醒"),
    "Schedule": ("计划", "排程"),
    "Starting from": ("开始日期", "開始日期"),
    # Form
    "Custom duration": ("自定义时长", "自訂時長"),
    "Use Custom Half-Life": ("使用自定义半衰期", "使用自訂半衰期"),
    "Dosing Defaults": ("剂量默认值", "劑量預設值"),
    "Dose Reference": ("剂量参考", "劑量參考"),
    "Custom substance (no dose data)": ("自定义物质（无剂量数据）", "自訂物質（無劑量資料）"),
    "Choose Color": ("选择颜色", "選擇顏色"),
    "Change Color": ("更改颜色", "變更顏色"),
    "New Custom Substance": ("新建自定义物质", "新建自訂物質"),
    "Edit Substance": ("编辑物质", "編輯物質"),
    "Duplicate Name": ("名称重复", "名稱重複"),
    # Help / Alerts
    # Notification copy
    "Stay hydrated": ("保持水分", "保持水分"),
    "Hydration check": ("饮水检查", "飲水檢查"),
    "Time to rest": ("该休息了", "該休息了"),
    "Have some water and a snack if you haven't recently.": (
        "如果最近还没喝水或吃东西，可以喝点水、吃点东西。",
        "如果最近還沒喝水或吃東西，可以喝點水、吃點東西。",
    ),
    # Comedown messages
    # Cumulative tips
    "Hydrate, eat, and try to get some sleep. Your heart has been working hard.": (
        "补水、吃饭并尝试入睡。你的心脏一直在努力工作。",
        "補水、吃飯並嘗試入睡。你的心臟一直在努力工作。",
    ),
    "Stay somewhere safe. Don't drive. Your coordination and judgment are affected.": (
        "留在安全的地方。不要开车。你的协调能力和判断力受到影响。",
        "留在安全的地方。不要開車。你的協調能力和判斷力受到影響。",
    ),
    # File operations
    "Couldn't access the selected file.": ("无法访问所选文件。", "無法存取所選檔案。"),
    # Interactions
    "Interaction Timeline": ("相互作用时间轴", "交互作用時間軸"),
    "Interaction Warning": ("相互作用警告", "交互作用警告"),
    "%lld Interactions Found": ("发现 %lld 个相互作用", "發現 %lld 個交互作用"),
    "^[%lld interaction](inflect: true) detected": (
        "检测到 %lld 个相互作用",
        "偵測到 %lld 個交互作用",
    ),
    "Choose at least 2 substances": ("请至少选择 2 种物质", "請至少選擇 2 種物質"),
    "A one-compartment model with population-average half-lives. Real overlap depends on your metabolism, dose, route, and tolerance.": (
        "单室模型，使用群体平均半衰期。实际重叠取决于你的代谢、剂量、途径和耐受性。",
        "單室模型，使用群體平均半衰期。實際重疊取決於你的代謝、劑量、途徑和耐受性。",
    ),
    # MoA / Pharmacology
    "Mechanism of Action": ("作用机制", "作用機制"),
    # Chemistry card and pharmacokinetics disclosure
    "Pharmacokinetics": ("药代动力学", "藥物動力學"),
    "Metabolism": ("代谢", "代謝"),
    "Recreational doses, not a prescribed amount": (
        "娱乐用剂量，并非处方用量",
        "娛樂用劑量，並非處方用量",
    ),
    "LD50 is rodent toxicity (order of magnitude), not a human safe dose.": (
        "LD50 为啮齿动物毒性（数量级参考），并非人体安全剂量。",
        "LD50 為齧齒動物毒性（數量級參考），並非人體安全劑量。",
    ),
    "IUPAC name": ("IUPAC 名称", "IUPAC 名稱"),
    "Molecular structure": ("分子结构", "分子結構"),
    "%lld atoms": ("%lld 个原子", "%lld 個原子"),
    "H-bond acceptors": ("氢键受体", "氫鍵受體"),
    "H-bond donors": ("氢键供体", "氫鍵供體"),
    "Melting point": ("熔点", "熔點"),
    "Boiling point": ("沸点", "沸點"),
    "LD50 (oral, rodent)": ("LD50（口服，啮齿动物）", "LD50（口服，齧齒動物）"),
    "LD50 (dermal, rodent)": ("LD50（皮肤，啮齿动物）", "LD50（皮膚，齧齒動物）"),
    "active": ("有活性", "有活性"),
    "inactive": ("无活性", "無活性"),
    "Primary Targets: ": (
        "主要作用位点：",
        "主要作用位點：",
    ),
    "Also known as": ("别名", "別名"),
    # Substance detail: misconceptions and the "for the curious" launcher
    "Combinations": ("组合", "組合"),
    "Guideline: %@": ("指南：%@", "指南：%@"),
    "Myth: %@": ("误解：%@", "誤解：%@"),
    "Retracted source: %@": ("已撤稿的来源：%@", "已撤稿的來源：%@"),
    # Calculator / PK
    "Concentration Curve": ("浓度曲线", "濃度曲線"),
    "Concentration Curves": ("浓度曲线", "濃度曲線"),
    "Current Estimated Amount": (
        "当前体内估算量",
        "目前體內估算量",
    ),
    "Peak concentration": ("峰值浓度", "峰值濃度"),
    "Reached after %@": ("%@ 后达到", "%@ 後達到"),
    "Peak %@": (
        "高峰期 %@",
        "高峰期 %@",
    ),
    "Conc": ("浓度", "濃度"),
    "Estimates from pharmacokinetic modeling.": (
        "基于药代动力学建模的估算。",
        "基於藥物動力學建模的估算。",
    ),
    "Half-life data not available for %@.": ("没有 %@ 的半衰期数据。", "沒有 %@ 的半衰期資料。"),
    "Half-life data unavailable for %@": ("无 %@ 的半衰期数据", "無 %@ 的半衰期資料"),
    "No effect timeline for this substance and route.": (
        "此物质和途径暂无效果时间轴。",
        "此物質和途徑暫無效果時間軸。",
    ),
    # "Also Active" — the metabolite surface.
    # Xcode extracts these with non-positional %@ keys, so the keys here use %@
    # too: a positional %1$@ key never matches and its translation never reaches
    # a user. The translated values may still use %1$@/%2$@ to reorder.
    "%@ stays active in your body long after %@ itself is gone.": (
        "在 %2$@ 本身已排出后很久，%1$@ 仍在体内保持活性。",
        "在 %2$@ 本身已排出後很久，%1$@ 仍在體內保持活性。",
    ),
    "About %@× %@'s activity at the %@.": (
        "在%3$@上，活性约为 %2$@ 的 %1$@ 倍。",
        "在%3$@上，活性約為 %2$@ 的 %1$@ 倍。",
    ),
    "About %@× %@'s activity, by one measurement.": (
        "据一项测定，活性约为 %2$@ 的 %1$@ 倍。",
        "據一項測定，活性約為 %2$@ 的 %1$@ 倍。",
    ),
    "About %@× as strong as %@, dose for dose.": (
        "按相同剂量计，强度约为 %2$@ 的 %1$@ 倍。",
        "按相同劑量計，強度約為 %2$@ 的 %1$@ 倍。",
    ),
    "About as strong as %@ at the %@.": (
        "在%2$@上，强度与 %1$@ 相当。",
        "在%2$@上，強度與 %1$@ 相當。",
    ),
    "Also measured at %@× %@'s %@ at the %@. A lab measurement, not clinical potency.": (
        "另在%4$@上测定值为 %2$@ %3$@的 %1$@ 倍。这是实验室测定值，并非临床效价。",
        "另在%4$@上測定值為 %2$@ %3$@的 %1$@ 倍。這是實驗室測定值，並非臨床效價。",
    ),
    "Also measured at %@× %@'s %@. A lab measurement, not clinical potency.": (
        "另有测定值为 %2$@ %3$@的 %1$@ 倍。这是实验室测定值，并非临床效价。",
        "另有測定值為 %2$@ %3$@的 %1$@ 倍。這是實驗室測定值，並非臨床效價。",
    ),
    "Measured at %@× %@'s %@ at the %@. A lab measurement, not clinical potency.": (
        "在%4$@上测定值为 %2$@ %3$@的 %1$@ 倍。这是实验室测定值，并非临床效价。",
        "在%4$@上測定值為 %2$@ %3$@的 %1$@ 倍。這是實驗室測定值，並非臨床效價。",
    ),
    "Measured at %@× %@'s %@. A lab measurement, not clinical potency.": (
        "测定值为 %2$@ %3$@的 %1$@ 倍。这是实验室测定值，并非临床效价。",
        "測定值為 %2$@ %3$@的 %1$@ 倍。這是實驗室測定值，並非臨床效價。",
    ),
    "Molecule for molecule, %@ is about %@× as strong as %@, but how much of a dose converts isn't recorded here.": (
        "按分子计，%1$@ 的强度约为 %3$@ 的 %2$@ 倍，但一次剂量中有多少会转化，此处尚无记录。",
        "按分子計，%1$@ 的強度約為 %3$@ 的 %2$@ 倍，但一次劑量中有多少會轉化，此處尚無記錄。",
    ),
    "Molecule for molecule, %@ is about %@× as strong as %@, but only about %@%% of a dose becomes it.": (
        "按分子计，%1$@ 的强度约为 %3$@ 的 %2$@ 倍，但一次剂量中只有约 %4$@%% 会转化为它。",
        "按分子計，%1$@ 的強度約為 %3$@ 的 %2$@ 倍，但一次劑量中只有約 %4$@%% 會轉化為它。",
    ),
    "Molecule for molecule, %@ is about as strong as %@.": (
        "按分子计，%1$@ 的强度与 %2$@ 相当。",
        "按分子計，%1$@ 的強度與 %2$@ 相當。",
    ),
    "Molecule for molecule, about %@× as strong as %@.": (
        "按分子计，强度约为 %2$@ 的 %1$@ 倍。",
        "按分子計，強度約為 %2$@ 的 %1$@ 倍。",
    ),
    "What your body makes from this dose. Not a measured level.": (
        "身体从这次剂量中生成的物质。并非实测数值。",
        "身體從這次劑量中生成的物質。並非實測數值。",
    ),
    "Also Active": ("同时活跃", "同時活躍"),
    "Made by": ("生成酶", "生成酶"),
    "Share of dose": ("占剂量比例", "佔劑量比例"),
    "About as strong as %@, dose for dose.": (
        "按相同剂量计，强度与 %@ 相当。",
        "按相同劑量計，強度與 %@ 相當。",
    ),
    "Acts differently from %@, not simply stronger or weaker.": (
        "作用方式与 %@ 不同，并非单纯更强或更弱。",
        "作用方式與 %@ 不同，並非單純更強或更弱。",
    ),
    # ---- Curated divergent-metabolite editorial notes (MetaboliteEditorial.swift) ----
    "Normeperidine is a stimulating metabolite, not a painkiller. It builds up with repeated or high doses and lowers the seizure threshold, which is why meperidine isn't used for long-term pain.": (
        "去甲哌替啶是一种兴奋性代谢物，不是止痛药。它在反复或大剂量使用时蓄积，降低癫痫发作阈值，这就是哌替啶不用于长期镇痛的原因。",
        "去甲哌替啶是一種興奮性代謝物，不是止痛藥。它在反覆或大劑量使用時蓄積，降低癲癇發作閾值，這就是哌替啶不用於長期鎮痛的原因。",
    ),
    "Desipramine is a marketed antidepressant in its own right, and more noradrenergic than imipramine. As it forms, the effect shifts toward the more activating end.": (
        "地昔帕明本身就是一种上市的抗抑郁药，比丙咪嗪更偏向去甲肾上腺素能。随着它的生成，效应向更具激活性的方向转移。",
        "地昔帕明本身就是一種上市的抗憂鬱藥，比丙咪嗪更偏向正腎上腺素能。隨著它的生成，效應向更具活化性的方向轉移。",
    ),
    "The desmethyl metabolite shifts clomipramine's strongly serotonergic action toward noradrenaline, so the two don't act quite alike. The balance moves as the metabolite accumulates.": (
        "去甲基代谢物将氯丙咪嗪强烈的血清素能作用向去甲肾上腺素方向转移，因此两者的作用并不完全相同。随着代谢物蓄积，平衡发生变化。",
        "去甲基代謝物將氯丙咪嗪強烈的血清素能作用向正腎上腺素方向轉移，因此兩者的作用並不完全相同。隨著代謝物蓄積，平衡發生變化。",
    ),
    "Norbuprenorphine acts differently from buprenorphine. It behaves more like a full opioid agonist and contributes to respiratory effects, which buprenorphine's own ceiling doesn't fully predict.": (
        "去甲丁丙诺啡的作用方式不同于丁丙诺啡。它更像完全阿片激动剂，对呼吸抑制有贡献，而丁丙诺啡自身的天花板效应并不能完全预测这一点。",
        "去甲丁基原啡因的作用方式不同於丁基原啡因。它更像完全鴉片促效劑，對呼吸抑制有貢獻，而丁基原啡因自身的封頂效應並不能完全預測這一點。",
    ),
    "Norephedrine (phenylpropanolamine) is a peripheral sympathomimetic. It raises blood pressure and narrows blood vessels more than amphetamine's central action would predict, adding cardiovascular load the parent's CNS profile doesn't warn about.": (
        "去甲麻黄碱（苯丙醇胺）是一种外周拟交感神经药。它升高血压和收缩血管的程度超过苯丙胺的中枢作用所能预测的，增加了母体药物 CNS 特征所未提示的心血管负荷。",
        "去甲麻黃鹼（苯丙醇胺）是一種周邊擬交感神經藥。它升高血壓和收縮血管的程度超過安非他命的中樞作用所能預測的，增加了母體藥物 CNS 特徵所未提示的心血管負荷。",
    ),
    "7-aminoclonazepam has no meaningful activity at GABA-A. It is used as a urine marker for clonazepam exposure.": (
        "7-氨基氯硝西泮在 GABA-A 上无显著活性。它用作氯硝西泮暴露的尿液标志物。",
        "7-胺基氯硝西泮在 GABA-A 上無顯著活性。它用作氯硝西泮暴露的尿液標誌物。",
    ),
    "Norfenfluramine is a more potent serotonin releaser than fenfluramine itself. It drives much of the pharmacological effect, including the 5-HT₂B agonism linked to cardiac valve damage in the 1990s weight-loss era.": (
        "去甲芬氟拉明是比芬氟拉明更强效的血清素释放剂。它驱动了大部分药理效应，包括与 1990 年代减肥时期心脏瓣膜损伤相关的 5-HT₂B 激动作用。",
        "去甲芬氟拉明是比芬氟拉明更強效的血清素釋放劑。它驅動了大部分藥理效應，包括與 1990 年代減肥時期心臟瓣膜損傷相關的 5-HT₂B 促效作用。",
    ),
    "This unusual Phase II conjugate retains the nor-mephedrone core. Whether it has pharmacological activity is unknown, but its long plasma half-life means it lingers well past mephedrone's short duration.": (
        "这种不寻常的 II 相结合物保留了去甲甲卡西酮的核心结构。是否具有药理活性尚不明确，但其较长的血浆半衰期意味着它在甲卡西酮的短暂作用期过后仍会存留。",
        "這種不尋常的 II 相結合物保留了去甲甲卡西酮的核心結構。是否具有藥理活性尚不明確，但其較長的血漿半衰期意味著它在甲卡西酮的短暫作用期過後仍會存留。",
    ),
    "Cotinine has negligible nicotinic activity. It is the standard biomarker for tobacco exposure, and its long half-life (~16 hours) keeps it detectable in blood and urine days after the last cigarette.": (
        "可替宁的烟碱活性可忽略。它是烟草暴露的标准生物标志物，约 16 小时的长半衰期使其在最后一支烟后数天仍可在血液和尿液中检出。",
        "可替寧的菸鹼活性可忽略。它是菸草暴露的標準生物標誌物，約 16 小時的長半衰期使其在最後一支菸後數天仍可在血液和尿液中檢出。",
    ),
    "EDDP has no opioid activity. It is the main urine marker for methadone compliance monitoring.": (
        "EDDP 无阿片活性。它是美沙酮依从性监测的主要尿液标志物。",
        "EDDP 無鴉片活性。它是美沙冬依從性監測的主要尿液標誌物。",
    ),
    "M3G is morphine's major metabolite (~60% of the dose) and has no analgesic activity. At high concentrations it's neuroexcitatory, contributing to myoclonus and paradoxical pain increase rather than pain relief. It accumulates in renal impairment, which is why morphine dosing needs adjustment when kidneys are compromised.": (
        "M3G 是吗啡的主要代谢物（约占剂量的 60%），无镇痛活性。高浓度时具有神经兴奋性，导致肌阵挛和矛盾性疼痛加重而非缓解。它在肾功能损害时蓄积，这是肾功能不全时需要调整吗啡剂量的原因。",
        "M3G 是嗎啡的主要代謝物（約佔劑量的 60%），無鎮痛活性。高濃度時具有神經興奮性，導致肌陣攣和矛盾性疼痛加重而非緩解。它在腎功能損害時蓄積，這是腎功能不全時需要調整嗎啡劑量的原因。",
    ),
    "A binding-affinity measurement, not clinical potency.": (
        "这是受体结合亲和力的测定值，并非临床效价。",
        "這是受體結合親和力的測定值，並非臨床效價。",
    ),
    "A lab measurement, not clinical potency.": (
        "这是实验室测定值，并非临床效价。",
        "這是實驗室測定值，並非臨床效價。",
    ),
    "How strong it is compared to %@ hasn't been established.": (
        "其相对于 %@ 的强度尚无定论。",
        "其相對於 %@ 的強度尚無定論。",
    ),
    "binding affinity": ("结合亲和力", "結合親和力"),
    "activity": ("活性", "活性"),
    "Opens this substance in the library.": ("在物质库中打开该物质。", "在物質庫中開啟該物質。"),
    "%@ days": ("%@ 天", "%@ 天"),
    "µ-opioid receptor": ("µ-阿片受体", "µ-鴉片受體"),
    "\u03ba-opioid receptor": ("\u03ba-阿片受体", "\u03ba-鴉片受體"),
    "\u03b4-opioid receptor": ("\u03b4-阿片受体", "\u03b4-鴉片受體"),
    "norepinephrine transporter": (
        "去甲肾上腺素转运体",
        "正腎上腺素轉運體",
    ),
    "dopamine transporter": ("多巴胺转运体", "多巴胺轉運體"),
    "GABA-A receptor": ("GABA-A 受体", "GABA-A 受體"),
    "NMDA receptor": ("NMDA 受体", "NMDA 受體"),
    "nicotinic receptor": ("烟碱型受体", "菸鹼型受體"),
    "eliminated": ("已消除", "已消除"),
    "t½ = %@": ("半衰期 = %@", "半衰期 = %@"),
    "t½ %@": ("半衰期 %@", "半衰期 %@"),
    "%lld%% eliminated": ("%lld%% 已消除", "%lld%% 已消除"),
    # Volumetric dosing
    "Extremely Potent Substance": ("极强效物质", "極強效物質"),
    "Active in micrograms, a thousandth of a milligram. Always measure volumetrically. You cannot dose this by eye.": (
        "微克量级即有效，即一毫克的千分之一。必须容积法测量。无法靠目测给药。",
        "微克量級即有效，即一毫克的千分之一。必須容積法測量。無法靠目測給藥。",
    ),
    # Help / Crisis
    "If you need help right now:": ("如果你现在需要帮助：", "如果你現在需要協助："),
    "While you wait or if you just need to calm down:": (
        "在等待时，或如果你只是想冷静下来：",
        "在等待時，或如果你只是想冷靜下來：",
    ),
    "Breathe slowly: 4 seconds in, hold for 4, out for 4.": (
        "慢慢呼吸：吸气 4 秒、屏住 4 秒、呼气 4 秒。",
        "慢慢呼吸：吸氣 4 秒、屏住 4 秒、呼氣 4 秒。",
    ),
    "Put your feet flat on the floor. Feel the ground beneath you.": (
        "将双脚平放在地板上。感受脚下的地面。",
        "將雙腳平放在地板上。感受腳下的地面。",
    ),
    "Name 5 things you can see. 4 you can touch. 3 you can hear.": (
        "说出 5 件你看到的事物、4 件能触摸的、3 件能听到的。",
        "說出 5 件你看到的事物、4 件能觸摸的、3 件能聽到的。",
    ),
    "Take a breath.": ("深呼吸。", "深呼吸。"),
    "You are not alone. People care about you and help is available.": (
        "你并不孤单。有人关心你，也有可用的帮助。",
        "你並不孤單。有人關心你，也有人隨時提供協助。",
    ),
    "Emergency Services": ("紧急服务", "緊急服務"),
    "Emergency Services: %@": (
        "紧急服务：%@",
        "緊急服務：%@",
    ),
    "Copy Summary for Emergency Services": ("为紧急服务复制摘要", "為緊急服務複製摘要"),
    "Copies a plain-text summary of substances and recent doses to share with emergency responders.": (
        "将物质和最近剂量的纯文本摘要复制到剪贴板，以便与急救人员分享。",
        "將物質和最近劑量的純文字摘要複製到剪貼簿，以便與急救人員分享。",
    ),
    # Recovery / Comedown
    "Recovery Guide": ("恢复指南", "恢復指南"),
    "Recovering Now": (
        "此刻恢复中",
        "此刻恢復中",
    ),
    "Recovery Tips": ("恢复提示", "恢復提示"),
    "Total in Your Body": ("体内总量", "體內總量"),
    # Dose detail: session language.
    "In Your Body": (
        "体内",
        "體內",
    ),
    "About %@ (%@)": ("关于%1$@（%2$@）", "關於%1$@（%2$@）"),
    "with %@": ("同服 %@", "同服 %@"),
    "+ %lld more": ("还有 %lld 条", "還有 %lld 筆"),
    "Effects ended ~%@": ("效果已于 ~%@ 结束", "效果已於 ~%@ 結束"),
    "Effects ended ~%@ · cleared ~%@": (
        "效果已于 ~%1$@ 结束 · 约 %2$@ 清除",
        "效果已於 ~%1$@ 結束 · 約 %2$@ 清除",
    ),
    "Hydrate: water or electrolyte drinks, sip steadily": (
        "补水：水或电解质饮料，小口慢饮",
        "補水：水或電解質飲料，小口慢飲",
    ),
    "Eat something nutritious: protein, carbs, and fruit": (
        "吃些营养食物：蛋白质、碳水化合物和水果",
        "吃些營養食物：蛋白質、碳水化合物和水果",
    ),
    "Light movement or stretching, nothing intense": (
        "轻度活动或拉伸，不要剧烈运动",
        "輕度活動或伸展，不要劇烈運動",
    ),
    "Put the phone down. Screens can amplify restlessness": (
        "放下手机。屏幕会加剧躁动感",
        "放下手機。螢幕會加劇躁動感",
    ),
    "Reach out to someone you trust if you feel overwhelmed": (
        "如果感到无法承受，向信任的人倾诉",
        "如果感到無法承受，向信任的人傾訴",
    ),
    # InteractionSeverity / Source labels
    "Dangerous": ("危险", "危險"),
    "Unsafe": ("不安全", "不安全"),
    "Caution": (
        "谨慎",
        "謹慎",
    ),
    "TripSit": ("TripSit", "TripSit"),
    # Adherence status
    "All taken": ("全部已服用", "全部已服用"),
    "Partially taken": ("部分已服用", "部分已服用"),
    "All missed": ("全部漏服", "全部漏服"),
    "Nothing due": ("暂无待服", "暫無待服"),
    # HelpView reassurance + tips
    "Put on familiar music": ("听熟悉的音乐", "聽熟悉的音樂"),
    "Familiar songs can ground you and bring comfort. Pick something you know well.": (
        "熟悉的歌曲能让你安定下来，也能带来慰藉。选一首你熟悉的。",
        "熟悉的歌曲能讓你安定下來，也能帶來慰藉。選一首你熟悉的。",
    ),
    "Call a friend or family member": ("打电话给朋友或家人", "打電話給朋友或家人"),
    "Emergency (Ambulance)": (
        "紧急服务（救护车）",
        "緊急服務（救護車）",
    ),
    "Emergency": ("紧急", "緊急"),
    "Suicide & Crisis Lifeline": ("自杀与危机援助热线", "自殺與危機援助熱線"),
    "Suicide Prevention": ("自杀预防", "自殺預防"),
    "Suicide Prevention Hotline": ("自杀预防热线", "自殺預防熱線"),
    "Suicide Crisis Helpline": ("自杀危机援助热线", "自殺危機援助熱線"),
    "Crisis Hotline": ("危机援助热线", "危機援助熱線"),
    "Crisis Text Line": ("危机短信专线", "危機簡訊專線"),
    "Lifeline": ("生命线", "生命線"),
    "Poison Control": ("中毒控制中心", "中毒控制中心"),
    "Poison Centre": ("中毒中心", "中毒中心"),
    "Poisons Centre": ("中毒中心", "中毒中心"),
    "Poisons Information": ("中毒信息", "中毒資訊"),
    "Psychological Help": ("心理援助", "心理援助"),
    "SAMHSA Helpline": ("SAMHSA 援助热线", "SAMHSA 援助熱線"),
    # Interaction descriptions
    "Combined respiratory depression. The leading cause of overdose death.": (
        "联合呼吸抑制。过量致死的首要原因。",
        "聯合呼吸抑制。過量致死的首要原因。",
    ),
    "Severe respiratory depression. Both substances suppress breathing.": (
        "严重呼吸抑制。两种物质都会抑制呼吸。",
        "嚴重呼吸抑制。兩種物質都會抑制呼吸。",
    ),
    "Respiratory depression and CNS shutdown. A potentially fatal combination.": (
        "呼吸抑制及中枢神经停摆。可能致命的组合。",
        "呼吸抑制及中樞神經停擺。可能致命的組合。",
    ),
    "Risk of serotonin syndrome and hypertensive crisis.": (
        "有血清素综合征和高血压危象的风险。",
        "有血清素症候群和高血壓危象的風險。",
    ),
    "Hypertensive crisis. A potentially fatal spike in blood pressure.": (
        "高血压危象。血压可能致命性飙升。",
        "高血壓危象。血壓可能致命性飆升。",
    ),
    "Risk of serotonin syndrome, especially with meperidine/pethidine, tramadol, and tapentadol.": (
        "有血清素综合征的风险，尤其是与哌替啶、曲马多和他喷他多。",
        "有血清素症候群的風險，尤其是與哌替啶、曲馬多和他噴他多。",
    ),
    "Respiratory depression and loss of consciousness. Very narrow safety margin.": (
        "呼吸抑制和意识丧失。安全边际极窄。",
        "呼吸抑制和意識喪失。安全邊際極窄。",
    ),
    "Severe respiratory depression. Both are GABAergic depressants.": (
        "严重呼吸抑制。两者都是 GABA 能中枢抑制药。",
        "嚴重呼吸抑制。兩者都是 GABA 能中樞抑制藥。",
    ),
    "Enhanced respiratory depression. Gabapentinoids increase opioid overdose risk.": (
        "加重的呼吸抑制。加巴喷丁类增加阿片类过量风险。",
        "加重的呼吸抑制。加巴噴丁類增加鴉片類過量風險。",
    ),
    "Stacking opioids is unpredictable. Respiratory depression risk compounds.": (
        "叠加阿片类不可预测。呼吸抑制风险叠加。",
        "疊加鴉片類不可預測。呼吸抑制風險疊加。",
    ),
    "Additive CNS and respiratory depression. Antihistamines potentiate opioid sedation.": (
        "中枢和呼吸抑制相加。抗组胺药增强阿片类的镇静作用。",
        "中樞和呼吸抑制相加。抗組織胺藥增強鴉片類的鎮靜作用。",
    ),
    "Stimulants mask overdose signs. When they wear off, respiratory depression can emerge.": (
        "兴奋剂会掩盖过量的征兆。一旦消退，呼吸抑制可能浮现。",
        "興奮劑會掩蓋過量的徵兆。一旦消退，呼吸抑制可能浮現。",
    ),
    "Excessive sedation and respiratory depression risk.": (
        "过度镇静和呼吸抑制的风险。",
        "過度鎮靜和呼吸抑制的風險。",
    ),
    "Compounded CNS depression. Excessive sedation and impaired breathing.": (
        "叠加的中枢抑制。过度镇静和呼吸受损。",
        "疊加的中樞抑制。過度鎮靜和呼吸受損。",
    ),
    "Respiratory depression risk. Dissociatives can mask overdose signs.": (
        "有呼吸抑制的风险。解离剂会掩盖过量的征兆。",
        "有呼吸抑制的風險。解離劑會掩蓋過量的徵兆。",
    ),
    "Additive CNS and respiratory depression.": ("中枢和呼吸抑制相加。", "中樞和呼吸抑制相加。"),
    "Serotonin syndrome risk. Especially with DXM and other serotonergic dissociatives.": (
        "有血清素综合征的风险。尤其是与 DXM 等血清素能解离剂。",
        "有血清素症候群的風險。尤其是與 DXM 等血清素能解離劑。",
    ),
    "Cardiovascular strain. Combined stimulants raise heart rate and blood pressure.": (
        "心血管负荷。兴奋剂合用会提高心率和血压。",
        "心血管負荷。興奮劑合用會提高心率和血壓。",
    ),
    "Increased anxiety and vasoconstriction. Stimulants can intensify difficult trips.": (
        "焦虑加剧和血管收缩。兴奋剂会加重艰难的体验。",
        "焦慮加劇和血管收縮。興奮劑會加重艱難的體驗。",
    ),
    "Unpredictable intensification. Cannabis can trigger anxiety or thought loops.": (
        "不可预测的强化。大麻可能引发焦虑或思维循环。",
        "不可預測的強化。大麻可能引發焦慮或思緒反覆打轉。",
    ),
    "Risk of respiratory depression, aspiration, and loss of consciousness.": (
        "有呼吸抑制、误吸和意识丧失的风险。",
        "有呼吸抑制、誤吸和意識喪失的風險。",
    ),
    "Stacking benzodiazepines dramatically increases sedation and respiratory depression risk.": (
        "叠加苯二氮䓬类会显著增加镇静和呼吸抑制的风险。",
        "疊加苯二氮平類會顯著增加鎮靜和呼吸抑制的風險。",
    ),
    "SSRIs typically reduce psychedelic effects but may increase risk with some compounds.": (
        "SSRI 通常会减弱迷幻效应，但与某些化合物可能增加风险。",
        "SSRI 通常會減弱迷幻效應，但與某些化合物可能增加風險。",
    ),
    "Serotonin accumulation risk. Combining serotonergic agents increases toxicity chance.": (
        "血清素累积的风险。联合血清素能药物会增加毒性几率。",
        "血清素累積的風險。聯合血清素能藥物會增加毒性機率。",
    ),
    "Overlapping serotonin reuptake inhibition. Increased serotonin syndrome risk.": (
        "血清素再摄取抑制重叠。血清素综合征的风险增加。",
        "血清素再攝取抑制重疊。血清素症候群的風險增加。",
    ),
    "SSRIs inhibit TCA metabolism. Risk of TCA toxicity and serotonin syndrome.": (
        "SSRI 抑制 TCA 代谢。有 TCA 中毒和血清素综合征的风险。",
        "SSRI 抑制 TCA 代謝。有 TCA 中毒和血清素症候群的風險。",
    ),
    "Increased heart rate and blood pressure: cardiovascular strain.": (
        "心率和血压增加：心血管压力。",
        "心率和血壓增加：心血管壓力。",
    ),
    "Stimulants mask alcohol impairment, so it is easy to drink too much.": (
        "兴奋剂会掩盖酒精损害，因此很容易喝得过量。",
        "興奮劑會掩蓋酒精損害，因此很容易喝得過量。",
    ),
    "Compounded drowsiness and impaired coordination.": (
        "叠加的嗜睡和协调受损。",
        "疊加的嗜睡和協調受損。",
    ),
    "Measured Interactions": (
        "实测相互作用",
        "實測交互作用",
    ),
    "Kᵢ %@ µM": (
        "Kᵢ %@ µM",
        "Kᵢ %@ µM",
    ),
    "Additive CNS depression. More sedation and impairment.": (
        "中枢抑制相加。镇静和损害加剧。",
        "中樞抑制相加。鎮靜和損害加劇。",
    ),
    "Combined respiratory depression with no ceiling. Barbiturates deepen an opioid's suppression of breathing until it stops.": (
        "呼吸抑制相加且没有封顶。巴比妥类会不断加深阿片类对呼吸的抑制，直到呼吸停止。",
        "呼吸抑制相加且沒有封頂。巴比妥類會不斷加深鴉片類對呼吸的抑制，直到呼吸停止。",
    ),
    "Life-threatening respiratory depression. A barbiturate opens the GABA-A channel directly rather than modulating it, so this stacks past the point where benzodiazepines alone level off.": (
        "危及生命的呼吸抑制。巴比妥类直接打开 GABA-A 通道，而不只是调节它，因此这一组合会越过苯二氮䓬类单用时趋于平缓的那个点继续叠加。",
        "危及生命的呼吸抑制。巴比妥類直接打開 GABA-A 通道，而不只是調節它，因此這一組合會越過苯二氮平類單用時趨於平緩的那個點繼續疊加。",
    ),
    "Life-threatening respiratory depression and loss of consciousness. The classic fatal combination.": (
        "危及生命的呼吸抑制与意识丧失。典型的致命组合。",
        "危及生命的呼吸抑制與意識喪失。典型的致命組合。",
    ),
    "Severe respiratory depression. Two direct-acting depressants with no shared ceiling.": (
        "严重呼吸抑制。两种直接起效的中枢抑制药，两者之间没有共同的上限。",
        "嚴重呼吸抑制。兩種直接起效的中樞抑制藥，兩者之間沒有共同的上限。",
    ),
    "Additive depression with no ceiling, and the margin between a sedating dose and a fatal dose is already narrow.": (
        "剂量相加且不会趋于平缓，而镇静剂量与致死剂量之间的差距本就很窄。",
        "劑量相加且不會趨於平緩，而鎮靜劑量與致死劑量之間的差距本就很窄。",
    ),
    "Additive sedation and respiratory depression.": (
        "镇静与呼吸抑制相加。",
        "鎮靜與呼吸抑制相加。",
    ),
    "Heavy additive sedation. Deep drowsiness and impaired breathing.": (
        "镇静作用强烈相加。深度嗜睡与呼吸受损。",
        "鎮靜作用強烈相加。深度嗜睡與呼吸受損。",
    ),
    "Additive CNS and respiratory depression, with a raised risk of vomiting while unresponsive.": (
        "中枢与呼吸抑制相加，并且在失去反应时呕吐的风险升高。",
        "中樞與呼吸抑制相加，並且在失去反應時嘔吐的風險升高。",
    ),
    "Additive sedation, low blood pressure, and slow heart rate.": (
        "镇静、低血压与心率减慢相加。",
        "鎮靜、低血壓與心率減慢相加。",
    ),
    "Additive sedation and next-day impairment.": (
        "镇静相加，次日仍有功能损害。",
        "鎮靜相加，次日仍有功能損害。",
    ),
    "Additive sedation, dizziness, and slowed reaction time.": (
        "镇静、头晕与反应变慢相加。",
        "鎮靜、頭暈與反應變慢相加。",
    ),
    "Stacking gabapentinoids compounds sedation and respiratory depression risk.": (
        "叠加加巴喷丁类会加重镇静和呼吸抑制的风险。",
        "疊加加巴噴丁類會加重鎮靜和呼吸抑制的風險。",
    ),
    "Compounded dissociation. Disorientation and loss of motor control.": (
        "叠加的解离。定向障碍和运动控制丧失。",
        "疊加的解離。定向障礙和運動控制喪失。",
    ),
    "Serotonin depletion and neurotoxicity risk. Allow adequate recovery between uses.": (
        "血清素耗竭和神经毒性的风险。使用间隔应足够长以便恢复。",
        "血清素耗竭和神經毒性的風險。使用間隔應足夠長以便恢復。",
    ),
    "Some combinations increase serotonin or seizure risk. Monitor for symptoms.": (
        "某些组合会增加血清素或癫痫的风险。注意监测症状。",
        "某些組合會增加血清素或癲癇的風險。注意監測症狀。",
    ),
    "Cardiovascular strain and serotonin risk. Watch your heart rate and blood pressure.": (
        "心血管负荷与血清素风险。注意你的心率和血压。",
        "心血管負荷與血清素風險。注意你的心率和血壓。",
    ),
    "Combined QTc prolongation risk. Monitor cardiac rhythm.": (
        "联合 QTc 延长的风险。监测心律。",
        "聯合 QTc 延長的風險。監測心律。",
    ),
    "Additive CNS depression. More sedation and impaired coordination.": (
        "中枢抑制相加。镇静加剧、协调受损。",
        "中樞抑制相加。鎮靜加劇、協調受損。",
    ),
    "Additive sedation. Drowsiness and impaired coordination may increase.": (
        "镇静相加。可能加剧嗜睡和协调受损。",
        "鎮靜相加。可能加劇嗜睡和協調受損。",
    ),
    "Additive CNS depression. Sedation and respiratory depression risk may rise.": (
        "中枢抑制相加。可能加剧镇静和呼吸抑制的风险。",
        "中樞抑制相加。可能加劇鎮靜和呼吸抑制的風險。",
    ),
    "Additive impairment. More dizziness, drowsiness, and slower reactions.": (
        "损害相加。头晕、嗜睡和反应延迟加剧。",
        "損害相加。頭暈、嗜睡和反應延遲加劇。",
    ),
    # Non-English-name emergency services — keep as proper nouns
    "1737 Need to Talk?": ("1737 Need to Talk?", "1737 Need to Talk?"),
    "Acil Yardım": ("Acil Yardım", "Acil Yardım"),
    "Centre Antipoison de Paris": ("Centre Antipoison de Paris", "Centre Antipoison de Paris"),
    "Centre de Prévention du Suicide": (
        "Centre de Prévention du Suicide",
        "Centre de Prévention du Suicide",
    ),
    "Centro de Informação Antivenenos": (
        "Centro de Informação Antivenenos",
        "Centro de Informação Antivenenos",
    ),
    "Emergências": ("Emergências", "Emergências"),
    "Giftinformationscentralen": ("Giftinformationscentralen", "Giftinformationscentralen"),
    "Giftlinjen": ("Giftlinjen", "Giftlinjen"),
    "Giftnotruf Berlin": ("Giftnotruf Berlin", "Giftnotruf Berlin"),
    "Hätänumero": ("Hätänumero", "Hätänumero"),
    "Información Toxicológica": ("Información Toxicológica", "Información Toxicológica"),
    "Kids Help Phone": ("Kids Help Phone", "Kids Help Phone"),
    "Linka první psychické pomoci": (
        "Linka první psychické pomoci",
        "Linka první psychické pomoci",
    ),
    "Línea 024": ("Línea 024", "Línea 024"),
    "Línea 113 Salud": ("Línea 113 Salud", "Línea 113 Salud"),
    "Línea Vida": ("Línea Vida", "Línea Vida"),
    "Línea de Emergencias": ("Línea de Emergencias", "Línea de Emergencias"),
    "Línea de Salud Mental": ("Línea de Salud Mental", "Línea de Salud Mental"),
    "Línea de la Vida": ("Línea de la Vida", "Línea de la Vida"),
    "MIELI Kriisipuhelin": ("MIELI Kriisipuhelin", "MIELI Kriisipuhelin"),
    "Medisinsk nødnummer": ("Medisinsk nødnummer", "Medisinsk nødnummer"),
    "Mind Självmordslinjen": ("Mind Självmordslinjen", "Mind Självmordslinjen"),
    "Myrkytystietokeskus": ("Myrkytystietokeskus", "Myrkytystietokeskus"),
    "NCMH Crisis Hotline": ("NCMH Crisis Hotline", "NCMH Crisis Hotline"),
    "Nödnummer": ("Nödnummer", "Nödnummer"),
    "Nødnummer": ("Nødnummer", "Nødnummer"),
    "Pieta": ("Pieta", "Pieta"),
    "Prévention du suicide": ("Prévention du suicide", "Prévention du suicide"),
    "SOS Amitié": ("SOS Amitié", "SOS Amitié"),
    "Samaritan Befrienders Hong Kong": (
        "Samaritan Befrienders Hong Kong",
        "Samaritan Befrienders Hong Kong",
    ),
    "Sanitätsnotruf": ("Sanitätsnotruf", "Sanitätsnotruf"),
    "Tele-MANAS": ("Tele-MANAS", "Tele-MANAS"),
    "Teléfono de la Esperanza": ("Teléfono de la Esperanza", "Teléfono de la Esperanza"),
    "Toxikologické informační středisko": (
        "Toxikologické informační středisko",
        "Toxikologické informační středisko",
    ),
    "Tísňová linka": ("Tísňová linka", "Tísňová linka"),
    "Ulusal Zehir Danışma Merkezi": (
        "Ulusal Zehir Danışma Merkezi",
        "Ulusal Zehir Danışma Merkezi",
    ),
    "Vergiftungsinformationszentrale": (
        "Vergiftungsinformationszentrale",
        "Vergiftungsinformationszentrale",
    ),
    "Zelfmoordlijn 1813": ("Zelfmoordlijn 1813", "Zelfmoordlijn 1813"),
    "Κέντρο Δηλητηριάσεων": ("Κέντρο Δηλητηριάσεων", "Κέντρο Δηλητηριάσεων"),
    "Mental Health Hotline": ("心理健康热线", "心理健康熱線"),
    "113 Zelfmoordpreventie": ("113 Zelfmoordpreventie", "113 Zelfmoordpreventie"),
    "Alarmnummer": ("Alarmnummer", "Alarmnummer"),
    "Ambulancia": ("Ambulancia", "Ambulancia"),
    "Befrienders": ("Befrienders", "Befrienders"),
    "Befrienders Kenya": ("Befrienders Kenya", "Befrienders Kenya"),
    "CVV (Centro de Valorização da Vida)": (
        "CVV (Centro de Valorização da Vida)",
        "CVV (Centro de Valorização da Vida)",
    ),
    "Centre Antipoisons": ("Centre Antipoisons", "Centre Antipoisons"),
    "Centro Antiveleni": ("Centro Antiveleni", "Centro Antiveleni"),
    "Die Dargebotene Hand": ("Die Dargebotene Hand", "Die Dargebotene Hand"),
    "EKAB": ("EKAB", "EKAB"),
    "ERAN Crisis Line": ("ERAN Crisis Line", "ERAN Crisis Line"),
    "Emergencias": ("Emergencias", "Emergencias"),
    "Emergencias (ECU 911)": ("Emergencias (ECU 911)", "Emergencias (ECU 911)"),
    "Emergenze": ("Emergenze", "Emergenze"),
    "FRANK Drug Helpline": ("FRANK Drug Helpline", "FRANK Drug Helpline"),
    "Giftinformasjonen": ("Giftinformasjonen", "Giftinformasjonen"),
    "Klimaka Crisis Line": ("Klimaka Crisis Line", "Klimaka Crisis Line"),
    "Livslinien": ("Livslinien", "Livslinien"),
    "Mental Helse": ("Mental Helse", "Mental Helse"),
    "Notruf": ("Notruf", "Notruf"),
    "Numer alarmowy": ("Numer alarmowy", "Numer alarmowy"),
    "SADAG Crisis Line": ("SADAG Crisis Line", "SADAG Crisis Line"),
    "SAMU": ("SAMU", "SAMU"),
    "SOS Voz Amiga": ("SOS Voz Amiga", "SOS Voz Amiga"),
    "Salud Responde": ("Salud Responde", "Salud Responde"),
    "Samaritans": ("Samaritans", "Samaritans"),
    "Samaritans of Singapore": ("Samaritans of Singapore", "Samaritans of Singapore"),
    "Samaritans of Thailand": ("Samaritans of Thailand", "Samaritans of Thailand"),
    "Servicios de Emergencia": ("Servicios de Emergencia", "Servicios de Emergencia"),
    "Telefon Zaufania": ("Telefon Zaufania", "Telefon Zaufania"),
    "Telefono Amico": ("Telefono Amico", "Telefono Amico"),
    "Telefonseelsorge": ("Telefonseelsorge", "Telefonseelsorge"),
    "Tox Info Suisse": ("Tox Info Suisse", "Tox Info Suisse"),
    "Urgences": ("Urgences", "Urgences"),
    "Vandrevala Foundation": ("Vandrevala Foundation", "Vandrevala Foundation"),
    "Yorisoi Hotline": ("Yorisoi Hotline", "Yorisoi Hotline"),
    # Insights stat cards
    "Entries": ("记录", "記錄"),
    "Substances": ("物质", "物質"),
    "All Substances": ("所有物质", "所有物質"),
    "Substances (%lld)": (
        "物质（%lld）",
        "物質（%lld）",
    ),
    "Select All": ("全选", "全選"),
    "Deselect All": ("取消全选", "取消全選"),
    "Most logged": ("记录最多", "記錄最多"),
    # Time of day chart
    # Volumetric dosing
    "Desired Concentration": ("所需浓度", "所需濃度"),
    "Substance Amount": ("物质剂量", "物質劑量"),
    "Solvent Volume": ("溶剂体积", "溶劑體積"),
    "Always label solutions with substance name and concentration.": (
        "始终用物质名称和浓度标记溶液。",
        "始終用物質名稱和濃度標記溶液。",
    ),
    "Use a milligram scale and graduated cylinder for accuracy.": (
        "使用毫克秤和量筒以确保精确。",
        "使用毫克秤和量筒以確保精確。",
    ),
    "Store solutions in clearly marked, child-proof containers.": (
        "将溶液存放在标识清楚、儿童无法打开的容器中。",
        "將溶液存放在標識清楚、兒童無法打開的容器中。",
    ),
    # Comedown guide section headers
    "What's happening": ("正在发生什么", "正在發生什麼"),
    "Right now": ("此刻", "此刻"),
    "Over the next hours": ("接下来几小时", "接下來幾小時"),
    "What to avoid": ("应避免的事", "應避免的事"),
    # Comedown guide bullet points — Stimulant
    "Dark room, comfortable temperature, no screens.": (
        "昏暗的房间、舒适的温度、远离屏幕。",
        "昏暗的房間、舒適的溫度、遠離螢幕。",
    ),
    # Comedown guide — Empathogen
    "Rest in a comfortable, calm space. Soft music or silence both work.": (
        "在舒适、平静的空间里休息。柔和的音乐或安静都可以。",
        "在舒適、平靜的空間裡休息。柔和的音樂或安靜都可以。",
    ),
    "A walk outside helps when you're ready.": (
        "准备好的时候，出去走走会有帮助。",
        "準備好的時候，出去走走會有幫助。",
    ),
    "Skip intense social situations. You may feel emotionally raw.": (
        "避免激烈的社交场合。你可能情绪敏感。",
        "避免激烈的社交場合。你可能情緒敏感。",
    ),
    "Don't judge your baseline mood by how you feel right now.": (
        "不要以现在的感受来判断你的基线情绪。",
        "不要以現在的感受來判斷你的基線情緒。",
    ),
    # Comedown guide — Psychedelic
    "Drink water. Wrap up in something comfortable.": (
        "喝水。裹上舒适的衣物。",
        "喝水。裹上舒適的衣物。",
    ),
    "Write down anything meaningful before the details fade.": (
        "在细节消失前记下任何有意义的内容。",
        "在細節消失前記下任何有意義的內容。",
    ),
    "Don't make big life decisions based on acute revelations. Wait a week.": (
        "不要根据当下的顿悟做出重大人生决定。等一周再说。",
        "不要根據當下的頓悟做出重大人生決定。等一週再說。",
    ),
    # Comedown guide — Dissociative
    "Motor coordination and spatial awareness may still be impaired.": (
        "运动协调和空间感知能力可能仍受影响。",
        "運動協調和空間感知能力可能仍受影響。",
    ),
    "Stay seated or lying down. Your balance may not be what you think it is.": (
        "保持坐姿或躺下。你的平衡感可能不如你以为的好。",
        "保持坐姿或躺下。你的平衡感可能不如你以為的好。",
    ),
    "Drink water. Eat something simple when your stomach allows.": (
        "喝水。胃能接受时吃些简单的食物。",
        "喝水。胃能接受時吃些簡單的食物。",
    ),
    "Stay somewhere safe with someone you trust if possible.": (
        "如果可能，留在安全的地方，有你信任的人在身边。",
        "如果可能，留在安全的地方，有你信任的人在身邊。",
    ),
    "Avoid stairs, sharp objects, and anything requiring fine motor skills.": (
        "避免楼梯、尖锐物体和任何需要精细动作的事。",
        "避免樓梯、尖銳物體和任何需要精細動作的事。",
    ),
    # Comedown guide — Opioid
    "Fresh air can help with the foggy, closed-in feeling.": (
        "新鲜空气有助于缓解迷糊和压抑感。",
        "新鮮空氣有助於緩解迷糊和壓抑感。",
    ),
    "Don't isolate yourself. Let someone know where you are.": (
        "不要独自一人。让某人知道你在哪里。",
        "不要獨自一人。讓某人知道你在哪裡。",
    ),
    # Comedown guide — Benzodiazepine
    "Breathing exercises: 4 seconds in, 7 seconds hold, 8 seconds out.": (
        "呼吸练习：吸气 4 秒、屏住 7 秒、呼气 8 秒。",
        "呼吸練習：吸氣 4 秒、屏住 7 秒、呼氣 8 秒。",
    ),
    "If this is frequent for you, consider talking to a professional about alternatives.": (
        "如果这对你来说很常见，可以考虑和专业人士聊聊替代方案。",
        "如果這對你來說很常見，可以考慮和專業人士聊聊替代方案。",
    ),
    # Comedown guide — Depressant
    "If nauseous, small sips of water and lying on your side help.": (
        "感到恶心时，小口喝水并侧卧有帮助。",
        "感到噁心時，小口喝水並側臥有幫助。",
    ),
    "A cool, dark room helps with headaches and overstimulation.": (
        "凉爽、昏暗的房间有助于缓解头痛和过度刺激。",
        "涼爽、昏暗的房間有助於緩解頭痛和過度刺激。",
    ),
    "Light food every few hours, even if you don't feel hungry.": (
        "每隔几小时吃些清淡的食物，即使不饿。",
        "每隔幾小時吃些清淡的食物，即使不餓。",
    ),
    "Fresh air and gentle movement when you're ready.": (
        "准备好时呼吸新鲜空气并轻度活动。",
        "準備好時呼吸新鮮空氣並輕度活動。",
    ),
    # Comedown guide — Cannabinoid
    "Appetite changes and sleep disruption are common after heavy sessions.": (
        "大量使用后，食欲变化和睡眠紊乱很常见。",
        "大量使用後，食慾變化和睡眠紊亂很常見。",
    ),
    # Comedown guide — Default (other)
    "Drink water and eat something nutritious.": ("喝水并吃些营养食物。", "喝水並吃些營養食物。"),
    "Rest in a comfortable, safe environment.": (
        "在舒适、安全的环境中休息。",
        "在舒適、安全的環境中休息。",
    ),
    "If you feel unwell, don't hesitate to call for help.": (
        "如果感到不适，不要犹豫，寻求帮助。",
        "如果感到不適，不要猶豫，尋求協助。",
    ),
    "Light food and fluids every few hours.": (
        "每隔几小时摄入清淡食物和水分。",
        "每隔幾小時攝入清淡食物和水分。",
    ),
    "Give yourself time.": (
        "给自己时间。",
        "給自己時間。",
    ),
    "Mixing adds risk.": ("混用增加风险。", "混用增加風險。"),
    "View Full Recovery Guide": ("查看完整恢复指南", "查看完整恢復指南"),
    # Reports
    # About / Sources
    # Onboarding-style sub-text in Settings
    # Form fields / Pickers
    "Select at least one day.": ("请至少选择一天。", "請至少選擇一天。"),
    # Cumulative
    "That's a high cumulative dose. %@": ("这是较高的累积剂量。%@", "這是較高的累積劑量。%@"),
    # Tags
    "#%@": ("#%@", "#%@"),
    # Insights stats
    "Activity": ("活动", "活動"),
    "Most common: %@ %@": (
        "最常见：%@ %@",
        "最常見：%@ %@",
    ),
    "Milestones": ("里程碑", "里程碑"),
    # Frequency-related
    # Distance / time formatted
    "%@ in · %@ left": (
        "已过 %1$@ · 剩 %2$@",
        "已過 %1$@ · 剩 %2$@",
    ),
    "%@ %@ left": ("剩 %@ %@", "剩 %@ %@"),
    "%@ %@ remaining after %@": (
        "%3$@ 后剩 %1$@ %2$@",
        "%3$@ 後剩 %1$@ %2$@",
    ),
    # Adherence
    "Taken %@": ("已服用 %@", "已服用 %@"),
    "%lld/%lld taken": ("%lld/%lld 已服用", "%lld/%lld 已服用"),
    # Day detail
    # Format strings
    "Log ^[%lld Item](inflect: true)": ("记录 %lld 个项目", "記錄 %lld 個項目"),
    "Log %@": ("记录 %@", "記錄 %@"),
    'Use "%@"': ("使用“%@”", "使用「%@」"),
    'A custom substance named "%@" already exists.': (
        "已存在名为“%@”的自定义物质。",
        "已存在名為「%@」的自訂物質。",
    ),
    'No substances match "%@"': ("没有匹配“%@”的物质", "沒有符合「%@」的物質"),
    # Substance entries summary
    "%lld entries across %lld substances": (
        "%lld 条记录，涉及 %lld 种物质",
        "%lld 筆記錄，涉及 %lld 種物質",
    ),
    "%lld results": ("%lld 个结果", "%lld 個結果"),
    "%lld%%": ("%lld%%", "%lld%%"),
    "(%@)": ("(%@)", "(%@)"),
    "%lldh": ("%lld 小时", "%lld 小時"),
    "%lld": ("%lld", "%lld"),
    # Single chars / passthrough
    "·": ("·", "·"),
    "•": ("•", "•"),
    "–": ("–", "–"),
    "S": ("S", "S"),
    "#": ("#", "#"),
    "0": ("0", "0"),
    "--": ("--", "--"),
    # Miscellaneous UI labels
    "Your History": (
        "你的历史",
        "你的歷史",
    ),
    "%@ %@": ("%@ %@", "%@ %@"),
    "%@ - %@ %@": ("%@ - %@ %@", "%@ - %@ %@"),
    "%@ – %@": ("%@ – %@", "%@ – %@"),
    "%@ – %@ %@": ("%@ – %@ %@", "%@ – %@ %@"),
    "%@ %@ · %@": (
        "%1$@ %2$@ · %3$@",
        "%1$@ %2$@ · %3$@",
    ),
    "%@ %@ %@ on %@": ("%@ %@ %@ 于 %@", "%@ %@ %@ 於 %@"),
    "%@: %@ + %@": ("%@:%@ + %@", "%@:%@ + %@"),
    "%@, %@": ("%@,%@", "%@,%@"),
    "%@+ %@": ("%@+ %@", "%@+ %@"),
    "%@ (%lld)": ("%@ (%lld)", "%@ (%lld)"),
    "%@ +%lld more": ("%1$@ +%2$lld 项", "%1$@ +%2$lld 項"),
    "Duration": ("持续时间", "持續時間"),
    "30D": ("30天", "30天"),
    "7D": ("7天", "7天"),
    "90D": ("90天", "90天"),
    "Adherence": ("依从性", "依從性"),
    "Concentration": ("浓度", "濃度"),
    "Interactions": ("相互作用", "交互作用"),
    "Recovery": ("恢复", "恢復"),
    "Solvent Needed": ("所需溶剂", "所需溶劑"),
    "Usage": ("使用", "使用"),
    # Crisis help links
    "Text HOME to 741741": ("发送 HOME 至 741741", "傳送 HOME 至 741741"),
    # Inflected plurals: use these, never a hand-rolled "s"/"ies" suffix
    "^[%lld substance](inflect: true)": ("%lld 种物质", "%lld 種物質"),
    "^[%lld result](inflect: true)": ("%lld 个结果", "%lld 個結果"),
    # The deep-pharmacology sections (Genetics, Target Evidence, concentration
    # thresholds) and the drug-class write-ups under Tools › Education.
    "^[%lld group](inflect: true)": ("%lld 个分类", "%lld 個分類"),
    "Genetics": ("基因", "基因"),
    "Target Evidence": ("靶点证据", "靶點證據"),
    "Pathway bias": ("通路偏向", "通路偏向"),
    "Receptor complex": ("受体复合物", "受體複合物"),
    "In vivo": ("体内", "體內"),
    "Drug Classes": ("药物类别", "藥物類別"),
    "No Classes": ("暂无类别", "暫無類別"),
    "Shared mechanism": ("共同机制", "共同機制"),
    "Shared kinetics": ("共同药代动力学", "共同藥物動力學"),
    "Shared safety profile": ("共同安全性特征", "共同安全性特徵"),
    "Structure and activity": ("构效关系", "構效關係"),
    "References": ("参考文献", "參考文獻"),
    "^[%lld other substance](inflect: true)": ("另有 %lld 种物质", "另有 %lld 種物質"),
    "^[%lld more combination](inflect: true)": ("另有 %lld 种组合", "另有 %lld 種組合"),
    "^[%lld entry](inflect: true)": ("%lld 条记录", "%lld 筆記錄"),
    "^[%lld item](inflect: true)": ("%lld 项", "%lld 項"),
    # Library browse: family blurbs, favorites card, not-found state
    "κ-opioid agonists: salvia, salvinorin A.": (
        "κ-阿片受体激动剂：墨西哥鼠尾草、沙维诺林A。",
        "κ-鴉片受體促效劑：墨西哥鼠尾草、沙維諾林A。",
    ),
    "Substance Not Found": ("未找到物质", "未找到物質"),
    "“%@” isn’t in the library anymore. It may have been renamed or merged.": (
        "“%@”已不在物质库中，可能已被重命名或合并。",
        "「%@」已不在物質庫中，可能已被重新命名或合併。",
    ),
    # Accessibility labels and chart descriptions
    "Previous Month": ("上个月", "上個月"),
    "Next Month": ("下个月", "下個月"),
    "Select Month": ("选择月份", "選擇月份"),
    "Add Custom Substance": ("添加自定义物质", "新增自訂物質"),
    "Concentration curve": ("浓度曲线", "濃度曲線"),
    "Elimination curve for %@": ("%@ 的消除曲线", "%@ 的消除曲線"),
    "%@ %@ remaining, %lld%% eliminated, half-life %@": (
        "剩余 %1$@ %2$@，已消除 %3$lld%%，半衰期 %4$@",
        "剩餘 %1$@ %2$@，已消除 %3$lld%%，半衰期 %4$@",
    ),
    "Peak after %@, %@ of %@ %@ remaining now": (
        "%1$@ 后达到峰值，%3$@ %4$@ 中目前剩余 %2$@",
        "%1$@ 後達到峰值，%3$@ %4$@ 中目前剩餘 %2$@",
    ),
    # Color picker validation errors
    # Stacked-lane (small multiples) timeline preference
    "Stack Busy Sessions": (
        "拆分繁忙场次图表",
        "拆分繁忙場次圖表",
    ),
    # Ceiling Effect tool
    "Ceiling Effect": ("封顶效应", "封頂效應"),
    "When dose and exposure aren't proportional": (
        "当剂量与暴露不成正比时",
        "當劑量與暴露不成正比時",
    ),
    "When dose and effect aren't proportional": (
        "当剂量与效应不成正比时",
        "當劑量與效應不成正比時",
    ),
    "Saturable elimination: exposure climbs faster than dose": (
        "可饱和消除：暴露量比剂量增长得更快",
        "可飽和消除：暴露量比劑量增長得更快",
    ),
    "Saturable activation: effect hits a ceiling": (
        "可饱和激活：效应触及上限",
        "可飽和活化：效應觸及上限",
    ),
    "1 drink": ("1 杯", "1 杯"),
    "%lld drinks": ("%lld 杯", "%lld 杯"),
    "%lld mg": ("%lld 毫克", "%lld 毫克"),
    "Alcohol (ethanol)": ("酒精（乙醇）", "酒精（乙醇）"),
    "GHB / GBL": ("GHB / GBL", "GHB / GBL"),
    "Codeine → morphine": ("可待因 → 吗啡", "可待因 → 嗎啡"),
    # Benzo equivalence converter
    "mg": ("mg", "mg"),
    "≈ %@ mg": ("≈ %@ mg", "≈ %@ mg"),
    "%@ mg %@ ≈ %@ mg %@": ("%@ mg %@ ≈ %@ mg %@", "%@ mg %@ ≈ %@ mg %@"),
    "(≈ %@ mg diazepam)": ("（≈ %@ mg 地西泮）", "（≈ %@ mg 地西泮）"),
    "~%lld min": ("~%lld 分钟", "~%lld 分鐘"),
    "~%@ h": ("~%@ 小时", "~%@ 小時"),
    "~%lld h": ("~%lld 小时", "~%lld 小時"),
    # Cannabis / 11-OH-THC
    "11-OH-THC": ("11-OH-THC", "11-OH-THC"),
    # Alcohol by-volume input
    "By Volume": ("按体积", "按體積"),
    "By Mass": ("按质量", "按質量"),
    "Session complete": (
        "场次已结束",
        "場次已結束",
    ),
    "Volume": ("容量", "容量"),
    "Strength": ("浓度", "濃度"),
    "% ABV": ("% 酒精度", "% 酒精度"),
    "Optional": ("可选", "可選"),
    "Beer": ("啤酒", "啤酒"),
    "Wine": ("葡萄酒", "葡萄酒"),
    "Shot": ("烈酒", "烈酒"),
    "Pint": ("品脱", "品脫"),
    "ethanol · ≈ %@ standard drinks": ("乙醇 · ≈ %@ 标准杯", "乙醇 · ≈ %@ 標準杯"),
    "%lld g": ("%lld g", "%lld g"),
    "Input": ("输入", "輸入"),
    "Volume unit": ("容量单位", "容量單位"),
    # Alcohol ALDH2 / acetaldehyde
    "I get the alcohol flush": ("我喝酒会脸红", "我喝酒會臉紅"),
    "Acetaldehyde": ("乙醛", "乙醛"),
    "Acetaldehyde (ALDH2)": ("乙醛（ALDH2）", "乙醛（ALDH2）"),
    "Elevated": ("偏高", "偏高"),
    "Very high": ("极高", "極高"),
    # Opioid safety: overdose after a tolerance reset
    # Tolerance-mechanism explainer
    "How tolerance works": ("耐受是如何形成的", "耐受是如何形成的"),
    "By mechanism": ("按机制", "按機制"),
    "Recovers in days": ("数天内恢复", "數天內恢復"),
    "Recovers over weeks": ("数周内恢复", "數週內恢復"),
    "Recovers over months": ("数月内恢复", "數月內恢復"),
    # Session detail "In Your Body" section and rows.
    "soon": ("很快", "很快"),
    "All recovery tips": ("全部恢复提示", "全部恢復提示"),
    "Shows the elimination curve": ("显示消除曲线", "顯示消除曲線"),
    # Effect Estimates screen: large title, one model card, taller graphs, two
    # bottom detail groups, and the "How this works" explainer.
    "Effect Estimates": ("效应估算", "效應估算"),
    "Experimental": ("实验性", "實驗性"),
    # US-spelled keys. The British-spelled keys with the same zh stay in the
    # catalog as stale orphans.
    "No half-life data. Elimination not modeled": (
        "无半衰期数据。未建模消除",
        "無半衰期資料。未建模消除",
    ),
    "How this works": ("运作原理", "運作原理"),
    # Unmodeled release-form explainer on session detail — why a Concerta draws a
    # dot, not a curve (D.4.4). Named form reorders in zh, so the two
    # drop-ins are positional (%1$@ = product, %2$@ = base substance).
    "Piru doesn't model a timeline for %@ %@. The session shows when each dose was taken, not how long it lasts.": (
        "Piru 无法为 %2$@（%1$@）绘制时间线。这个场次只显示每次用药的时间，而非其持续时长。",
        "Piru 無法為 %2$@（%1$@）繪製時間軸。這個場次只顯示每次用藥的時間，而非其持續時長。",
    ),
    "Piru doesn't model a timeline for these forms. The session shows when each dose was taken, not how long it lasts.": (
        "Piru 无法为这些剂型绘制时间线。这个场次只显示每次用药的时间，而非其持续时长。",
        "Piru 無法為這些劑型繪製時間軸。這個場次只顯示每次用藥的時間，而非其持續時長。",
    ),
    # Meds & reminders: hub, form, detail, card.
    "My Meds": ("我的用药", "我的用藥"),
    "Set up your daily medications and supplements": (
        "设置你的每日用药和补充剂",
        "設定你的每日用藥和補充劑",
    ),
    "Med": ("用药", "用藥"),
    "Meds": ("用药", "用藥"),
    "%lld meds": ("%lld 项用药", "%lld 項用藥"),
    "No Meds Yet": ("尚无用药", "尚無用藥"),
    "Add a Med": ("添加用药", "新增用藥"),
    "Add Your Meds": ("添加你的用药", "新增你的用藥"),
    "Edit Med": ("编辑用药", "編輯用藥"),
    "Delete Med": ("删除用药", "刪除用藥"),
    "Delete Med and %@": ("删除用药和%@", "刪除用藥和%@"),
    "Delete Product": ("删除制剂", "刪除製劑"),
    "Delete this product?": ("删除这个制剂？", "刪除這個製劑？"),
    "Doses you logged with it stay in your journal.": (
        "用它记录的剂量仍保留在日记中。",
        "用它記錄的劑量仍保留在日記中。",
    ),
    "Delete this med?": ("删除这项用药？", "刪除這項用藥？"),
    "Manage Meds…": ("管理用药…", "管理用藥…"),
    "Log Meds": ("记录用药", "記錄用藥"),
    "Med Reminders": ("用药提醒", "用藥提醒"),
    "Opens your meds": ("打开你的用药", "開啟你的用藥"),
    "Add a Time": ("添加时间", "新增時間"),
    "Anytime": ("随时", "隨時"),
    "anytime": ("随时", "隨時"),
    "As needed": ("按需", "按需"),
    "up to %lld× daily": ("每日最多 %lld 次", "每日最多 %lld 次"),
    "Up to %lld× daily": ("每日最多 %lld 次", "每日最多 %lld 次"),
    "%lld× daily": ("每日 %lld 次", "每日 %lld 次"),
    "also %@": ("另有 %@", "另有 %@"),
    "Default": ("默认", "預設"),
    "10 min later": ("10 分钟后", "10 分鐘後"),
    "10 and 30 min later": ("10 分钟和 30 分钟后", "10 分鐘和 30 分鐘後"),
    "Reminders on": ("提醒已开启", "提醒已開啟"),
    "Reminders off": ("提醒已关闭", "提醒已關閉"),
    "A reminder at each time. If you don't log it, Piru asks again %@ later.": (
        "在每个设定时间提醒你。如果还未记录，Piru 会在 %@ 后再次提醒。",
        "在每個設定時間提醒你。如果還未記錄，Piru 會在 %@ 後再次提醒。",
    ),
    "No set time. This med still counts toward adherence once per due day.": (
        "未设定时间。这项用药在每个应服日仍计入一次依从性。",
        "未設定時間。這項用藥在每個應服日仍計入一次依從性。",
    ),
    "Time to log %@: %@.": (
        "该记录 %@ 了：%@。",
        "該記錄 %@ 了：%@。",
    ),
    "Still need to log %@?": ("还需要记录 %@ 吗？", "還需要記錄 %@ 嗎？"),
    "Still need your %@ supplements?": ("还需要服用 %@ 的补剂吗？", "還需要服用 %@ 的補充劑嗎？"),
    "%@ supplements (%lld)": ("%@ 补剂（%lld）", "%@ 補充劑（%lld）"),
    "Take All": ("全部服用", "全部服用"),
    "Not taken yet": ("尚未服用", "尚未服用"),
    "Collapses the list": ("收起列表", "收合清單"),
    "Expands the list": ("展开列表", "展開清單"),
    # Quick Log: due-now strip, merged substances section.
    "Due now": ("现在该服用", "現在該服用"),
    "Due": ("待服用", "待服用"),
    "due": ("待服用", "待服用"),
    "%lld due": ("%lld 项待服用", "%lld 項待服用"),
    "%lld meds due": ("%lld 项用药待服用", "%lld 項用藥待服用"),
    # Adherence screen.
    "Add your meds to see adherence": ("添加你的用药以查看依从性", "新增你的用藥以查看依從性"),
    "%lld of %lld taken": ("已服用 %lld / %lld", "已服用 %lld / %lld"),
    # Continuous timeline ribbon.
    # "Timeline" itself is already translated above (时间轴).
    # Substance detail.
    "All phases": ("全部阶段", "全部階段"),
    # PK card: how many distinct studies stand behind one route.
    "%lld studies": ("%lld 项研究", "%lld 項研究"),
    # Intervention ledger — GABA discontinuation evidence.
    "Imipramine": ("丙米嗪", "丙米嗪"),
    "%lld–%lld days": ("%lld–%lld 天", "%lld–%lld 天"),
    "%lld–%lld hours": ("%lld–%lld 小时", "%lld–%lld 小時"),
    "n = %lld": ("n = %lld", "n = %lld"),
    "%lld trials": ("%lld项试验", "%lld項試驗"),
    "Pregabalin": ("普瑞巴林", "普瑞巴林"),
    "Valproate": ("丙戊酸盐", "丙戊酸鹽"),
    "Flumazenil": ("氟马西尼", "氟馬西尼"),
    "Melatonin": ("褪黑素", "褪黑素"),
    "Gabapentin": ("加巴喷丁", "加巴噴丁"),
    "Lithium": ("锂盐", "鋰鹽"),
    "Progesterone": ("黄体酮", "黃體酮"),
    "Ondansetron": ("昂丹司琼", "昂丹司瓊"),
    "Buspirone": ("丁螺环酮", "丁螺環酮"),
    "Propranolol": ("普萘洛尔", "普萘洛爾"),
    # Gabapentinoid α2δ class.
    "Gabapentinoids (α2δ)": (
        "加巴喷丁类（α2δ）",
        "加巴噴丁類（α2δ）",
    ),
    "Gabapentinoids": ("加巴喷丁类", "加巴噴丁類"),
    "Sedative tolerance builds; dependence can develop within weeks of daily use. Phenibut withdrawal is among the most severe.": (
        "镇静耐受性会逐渐建立；每日使用数周即可产生依赖。菲尼布特的戒断反应属于最严重的类型之一。",
        "鎮靜耐受性會逐漸建立；每日使用數週即可產生依賴。菲尼布特的戒斷反應屬於最嚴重的類型之一。",
    ),
    # GABA cognitive impairment safety note.
    # Phenibut protracted-withdrawal warning.
    # Detail level (UserProfile).
    "Detail Level": (
        "详细程度",
        "詳細程度",
    ),
    "How much pharmacology is shown by default on substance pages and in the Tolerance tool.": (
        "物质页面和耐受工具默认显示多少药理学内容。",
        "物質頁面和耐受工具預設顯示多少藥理學內容。",
    ),
    # Check-in times (CheckInOfferBanner, CheckInScheduleEditor).
    "Use the suggested times": ("使用建议的时间", "使用建議的時間"),
    "Reset to the suggested times": ("恢复为建议的时间", "恢復為建議的時間"),
    "Adjust these times": ("调整这些时间", "調整這些時間"),
    # Skins store (SkinWardrobe, OnboardingSkinsStep).
    "In partnership with substance.wiki ↗": (
        "与 substance.wiki 合作 ↗",
        "與 substance.wiki 合作 ↗",
    ),
    "Skins": ("皮肤", "皮膚"),
    "Free": (
        "免费",
        "免費",
    ),
    "Paid": (
        "付费",
        "付費",
    ),
    "Use This Skin": (
        "使用此皮肤",
        "使用此皮膚",
    ),
    "Unlock %@ · %@": (
        "解锁 %@ · %@",
        "解鎖 %@ · %@",
    ),
    "Everything, Forever": (
        "全部内容，永久拥有",
        "全部內容，永久擁有",
    ),
    "Every skin there is and every skin still to come.": (
        "现有的每一款皮肤，以及今后推出的每一款。",
        "現有的每一款皮膚，以及今後推出的每一款。",
    ),
    "Restore Purchases": (
        "恢复购买",
        "回復購買項目",
    ),
    "Waiting for Approval": (
        "等待批准",
        "等待批准",
    ),
    "Nothing to Restore": (
        "没有可恢复的购买",
        "沒有可恢復的購買",
    ),
    "Purchase Not Completed": (
        "购买未完成",
        "購買未完成",
    ),
    "The skin unlocks as soon as the purchase is approved.": (
        "购买获批后，皮肤会立即解锁。",
        "購買獲批後，皮膚會立即解鎖。",
    ),
    "This Apple Account has no Piru purchases.": (
        "此 Apple 账户没有 Piru 的购买记录。",
        "此 Apple 帳號沒有 Piru 的購買記錄。",
    ),
    "Nothing was charged. You can try again.": (
        "没有扣款。你可以再试一次。",
        "沒有扣款。你可以再試一次。",
    ),
    # TestFlight → App Store handover (UpdateNotice.appStoreRelease / .testFlightSkins, SkinsView).
    "Open App Store": ("打开 App Store", "開啟 App Store"),
    "Stay on TestFlight": (
        "留在 TestFlight",
        "留在 TestFlight",
    ),
    "See Skins": (
        "查看皮肤",
        "查看皮膚",
    ),
    "On the App Store": (
        "在 App Store 上",
        "在 App Store 上",
    ),
    "Get on the App Store": (
        "在 App Store 获取",
        "在 App Store 取得",
    ),
    "Paid skins are in the App Store version. You can still try any of them on here.": (
        "付费皮肤在 App Store 版里。你仍然可以在这里试用任意一款。",
        "付費皮膚在 App Store 版裡。你仍然可以在這裡試用任何一款。",
    ),
    "Skins are on the App Store now": (
        "皮肤现在在 App Store 上",
        "皮膚現在在 App Store 上",
    ),
    "Redeem a Code": (
        "兑换代码",
        "兌換代碼",
    ),
    # What CYP2D6 does to a substance (CYP2D6NoteSection).
    # Metabolizer variation chart
    "Fast metabolizer": ("快代谢型", "快代謝型"),
    "Slow metabolizer": ("慢代谢型", "慢代謝型"),
    "Genetic variation in %@ formation": (
        "%@ 生成的基因变异",
        "%@ 生成的基因變異",
    ),
    "Same dose, different conversion. The effect varies by genotype.": (
        "同样的剂量，不同的转化。效应因基因型而异。",
        "同樣的劑量，不同的轉化。效應因基因型而異。",
    ),
    # Insight group previews
    "substance modeled": ("种物质已建模", "種物質已建模"),
    "substances modeled": ("种物质已建模", "種物質已建模"),
    # Receptor load zoom
    "Wide": ("宽", "寬"),
    "Medium": ("中", "中"),
    "Zoom": ("缩放", "縮放"),
    # import file errors
    "This file isn't a Piru export or a PsychonautWiki journal.": (
        "此文件不是 Piru 导出文件，也不是 PsychonautWiki 日记。",
        "此檔案不是 Piru 匯出檔案，也不是 PsychonautWiki 日記。",
    ),
    "Import…": ("导入…", "匯入…"),
    "This backup is encrypted. Enter the passphrase it was made with.": (
        "此备份已加密。请输入创建它时使用的口令。",
        "此備份已加密。請輸入建立它時使用的通行碼。",
    ),
    "Unlock": (
        "解锁",
        "解鎖",
    ),
    "This file uses export format %lld, which this version of Piru can't read yet. Update Piru, then import it.": (
        "此文件使用导出格式 %lld，当前版本的 Piru 还无法读取。请更新 Piru 后再导入。",
        "此檔案使用匯出格式 %lld，目前版本的 Piru 還無法讀取。請更新 Piru 後再匯入。",
    ),
    "%@ The file was written by %@.": ("%@ 此文件由 %@ 导出。", "%@ 此檔案由 %@ 匯出。"),
    # Inventory entry by strength, due times, timeline lanes, grapefruit and ALDH2 settings
    "Open Injection Levels": ("打开注射水平", "開啟注射濃度"),
    "Entry": (
        "输入方式",
        "輸入方式",
    ),
    "Count × strength": (
        "片数 × 规格",
        "片數 × 規格",
    ),
    "Added at this strength, in the item's unit.": (
        "按此规格换算后，以该项目的单位计入。",
        "按此規格換算後，以該項目的單位計入。",
    ),
    "Due at %@": (
        "%@ 应服",
        "%@ 應服",
    ),
    "Your Body": (
        "你的身体",
        "你的身體",
    ),
    "Shows acetaldehyde buildup on alcohol entries. The ALDH2 variant slows its clearance, causing flushing.": (
        "在酒精记录上显示乙醛蓄积。ALDH2 变异会减慢乙醛清除，导致脸红。",
        "在酒精記錄上顯示乙醛蓄積。ALDH2 變異會減慢乙醛清除，導致臉紅。",
    ),
    # Strings the catalog carries, listed so the table and the catalog hold the
    # same set.
    "%@ %@ of %@ left.": ("%3$@还剩 %1$@ %2$@。", "%3$@還剩 %1$@ %2$@。"),
    "%@ and %@ over time; the model shows no overlapping window.": (
        "%@ 与 %@ 随时间变化；模型显示两者没有重叠的时段。",
        "%@ 與 %@ 隨時間變化；模型顯示兩者沒有重疊的時段。",
    ),
    "%@ g/mol": ("%@ g/mol", "%@ g/mol"),
    "%@ left": ("还剩 %@", "還剩 %@"),
    "with %@ %@ · %@ ago": ("与 %@ %@ 同用 · %@前", "與 %@ %@ 同用 · %@前"),
    "with %@ · %@ ago": ("与 %@ 同用 · %@前", "與 %@ 同用 · %@前"),
    "%@ → %@": ("%@ → %@", "%@ → %@"),
    "%@, source: %@": ("%@，来源：%@", "%@，來源：%@"),
    "%@h": ("%@ 小时", "%@ 小時"),
    "%@h ago": ("%@ 小时前", "%@ 小時前"),
    "%@–%@ days": ("%@–%@ 天", "%@–%@ 天"),
    "%@–%@ months": ("%@–%@ 个月", "%@–%@ 個月"),
    "%@–%@ weeks": ("%@–%@ 周", "%@–%@ 週"),
    "%lld distinct substances, %lld first recorded this period": (
        "%lld 种不同物质，其中 %lld 种为本期首次记录",
        "%lld 種不同物質，其中 %lld 種為本期首次記錄",
    ),
    "%lld doses": ("%lld 剂", "%lld 劑"),
    "%lld first recorded this period": ("本期首次记录 %lld 种", "本期首次記錄 %lld 種"),
    "%lld min": ("%lld 分钟", "%lld 分鐘"),
    "%lld of %lld": ("%lld / %lld", "%lld / %lld"),
    "%lld of %lld days about right or more": (
        "%lld / %lld 天和平时差不多或更强",
        "%lld / %lld 天和平時差不多或更強",
    ),
    "%lldd ago": ("%lld 天前", "%lld 天前"),
    "%lldh %lldm": ("%1$lld 小时 %2$lld 分钟", "%1$lld 小時 %2$lld 分鐘"),
    "%lldh %lldm ago": ("%1$lld 小时 %2$lld 分钟前", "%1$lld 小時 %2$lld 分鐘前"),
    "%lldh ago": ("%lld 小时前", "%lld 小時前"),
    "%lldm": ("%lld 分钟", "%lld 分鐘"),
    "%lldm ago": ("%lld 分钟前", "%lld 分鐘前"),
    "%lldmin": ("%lld 分钟", "%lld 分鐘"),
    "+%lld earlier": ("还有 %lld 次更早", "還有 %lld 次更早"),
    "0m": ("0 分钟", "0 分鐘"),
    "A passphrase is required.": ("需要口令。", "需要通行碼。"),
    "A warm shower or light stretching helps tight muscles.": (
        "冲个热水澡或做点轻柔拉伸，有助于放松紧绷的肌肉。",
        "沖個熱水澡或做點輕柔伸展，有助於放鬆緊繃的肌肉。",
    ),
    "AI-Assisted Content": ("AI 辅助内容", "AI 輔助內容"),
    "About Piru": ("关于 Piru", "關於 Piru"),
    "Acetaminophen (paracetamol) after heavy alcohol use adds stress to the liver.": (
        "大量饮酒后服用对乙酰氨基酚（扑热息痛）会加重肝脏负担。",
        "大量飲酒後服用乙醯胺酚（撲熱息痛）會加重肝臟負擔。",
    ),
    "Add the guideline reference range (%lld–%lld %@)": (
        "添加指南参考范围（%lld–%lld %@）",
        "新增指南參考範圍（%lld–%lld %@）",
    ),
    "Add to Favorites": ("添加到收藏", "加入收藏"),
    "After a stimulant wears off, fatigue, irritability and low mood are commonly reported.": (
        "兴奋剂消退之后，常有人感到疲劳、易怒和情绪低落。",
        "興奮劑消退之後，常有人感到疲勞、易怒和情緒低落。",
    ),
    "After regular use, a seizure or severe confusion on stopping is an emergency.": (
        "长期规律使用后，停药时出现抽搐或严重意识混乱属于急症。",
        "長期規律使用後，停藥時出現抽搐或嚴重意識混亂屬於急症。",
    ),
    "Alcohol acts on the same receptors, and the combination can stop breathing.": (
        "酒精作用于同一类受体，两者合用可能使呼吸停止。",
        "酒精作用於同一類受體，兩者合用可能使呼吸停止。",
    ),
    "Alcohol disrupts the sleep you need.": (
        "酒精会扰乱你需要的睡眠。",
        "酒精會擾亂你需要的睡眠。",
    ),
    "Alcohol, benzodiazepines and opioids on top of a dissociative raise the risk of stopped breathing.": (
        "在解离剂之上叠加酒精、苯二氮䓬类或阿片类，会提高呼吸停止的风险。",
        "在解離劑之上疊加酒精、苯二氮平類或鴉片類，會提高呼吸停止的風險。",
    ),
    "Alcohol, benzodiazepines and other depressants on top of an opioid raise the risk of stopped breathing.": (
        "在阿片类之上叠加酒精、苯二氮䓬类或其他中枢抑制药，会提高呼吸停止的风险。",
        "在鴉片類之上疊加酒精、苯二氮平類或其他中樞抑制藥，會提高呼吸停止的風險。",
    ),
    "All Database Sources": ("全部数据库来源", "全部資料庫來源"),
    "An estimate from population data, not a measurement. It doesn't say when another dose is safe.": (
        "这是基于人群数据的估计，不是测量值。它不说明何时再服一剂是安全的。",
        "這是基於人群資料的估計，不是測量值。它不說明何時再服一劑是安全的。",
    ),
    "An estimate from your logged injections, not a lab result. Piru never suggests a dose or target.": (
        "根据你记录的注射得出的估算，而非化验结果。Piru 从不建议剂量或目标。",
        "根據你記錄的注射得出的估算，而非檢驗結果。Piru 從不建議劑量或目標。",
    ),
    "Any": ("任意", "任意"),
    "You may need food and rest after several hours without them.": (
        "如果已经几个小时没吃东西或休息，你可能需要补充食物和休息。",
        "如果已經幾個小時沒吃東西或休息，你可能需要補充食物和休息。",
    ),
    "Apple Watch": ("Apple Watch", "Apple Watch"),
    "As a benzodiazepine wears off, rebound anxiety and restlessness are commonly reported.": (
        "苯二氮䓬类消退时，常有人出现反跳性焦虑和坐立不安。",
        "苯二氮平類消退時，常有人出現反跳性焦慮和坐立不安。",
    ),
    "As a depressant wears off, feeling shaky, anxious or nauseous is commonly reported.": (
        "中枢抑制药消退时，常有人感到发抖、焦虑或恶心。",
        "中樞抑制藥消退時，常有人感到發抖、焦慮或噁心。",
    ),
    "As an opioid fades, increased pain sensitivity, restlessness and mild nausea are commonly reported.": (
        "阿片类药效消退时，常有人出现痛觉敏感增加、坐立不安和轻度恶心。",
        "鴉片類藥效消退時，常有人出現痛覺敏感增加、坐立不安和輕度噁心。",
    ),
    "Automatic Live Activity": ("自动实时活动", "自動即時動態"),
    "Availability": ("获取方式", "取得方式"),
    "Avoid hot baths or showers alone. You may not feel temperature accurately.": (
        "避免独自泡热水澡或冲热水澡。你可能无法准确感知温度。",
        "避免獨自泡熱水澡或沖熱水澡。你可能無法準確感知溫度。",
    ),
    "Backing up…": ("正在备份…", "正在備份…"),
    "Backup": ("备份", "備份"),
    "Bacteriostatic water": ("抑菌注射用水", "抑菌注射用水"),
    "Be patient with yourself over the next few days.": (
        "接下来几天对自己耐心一点。",
        "接下來幾天對自己耐心一點。",
    ),
    "Breathe slowly. 4 seconds in, hold for 4, out for 4.": (
        "慢慢呼吸。吸气 4 秒，屏住 4 秒，呼气 4 秒。",
        "慢慢呼吸。吸氣 4 秒，屏住 4 秒，呼氣 4 秒。",
    ),
    "CAS": ("CAS 号", "CAS 號"),
    "Caffeine adds to the load on the heart.": (
        "咖啡因会增加心脏的负担。",
        "咖啡因會增加心臟的負擔。",
    ),
    "Caffeine amplifies rebound anxiety.": ("咖啡因会放大反跳性焦虑。", "咖啡因會放大反跳性焦慮。"),
    "Cannabis is widely reported to bring the effects back, sometimes unpleasantly.": (
        "许多报告提到大麻会把效果带回来，有时并不愉快。",
        "許多報告提到大麻會把效果帶回來，有時並不愉快。",
    ),
    "Check the arithmetic independently.": ("请另行核对这些算术。", "請另行核對這些算術。"),
    "Chemistry": ("化学信息", "化學資訊"),
    "Chest pain, a pounding heart that won't settle, or a severe headache needs medical help.": (
        "胸痛、心跳剧烈且无法平复，或严重头痛，需要就医。",
        "胸痛、心跳劇烈且無法平復，或嚴重頭痛，需要就醫。",
    ),
    "Clear Filters": ("清除筛选", "清除篩選"),
    "Collapses the model estimate": ("收起模型估计", "收起模型估計"),
    "Comedown and aftercare tips": ("药效回落与事后照护建议", "藥效回落與事後照護建議"),
    "Commonly reported early on. Small sips rather than gulps.": (
        "早期常见。小口喝，别大口灌。",
        "早期常見。小口喝，別大口灌。",
    ),
    "Commonly reported while a stimulating dose is active. The curve is an estimate and can't say when you will sleep.": (
        "在有兴奋作用的剂量仍然活跃期间很常见。曲线只是估计，无法说明你什么时候能睡着。",
        "在有興奮作用的劑量仍然活躍期間很常見。曲線只是估計，無法說明你什麼時候能睡著。",
    ),
    "Commonly reported with this class. A familiar person or place helps more than arguing with the thought.": (
        "这一类常见的报告。熟悉的人或地方，比和这个念头争辩更有用。",
        "這一類常見的報告。熟悉的人或地方，比和這個念頭爭辯更有用。",
    ),
    "Commonly reported with this class. The timeline can't say how long yours will last. Company and a quieter room are worth having.": (
        "这一类常见的报告。时间线无法说明你的会持续多久。有人陪伴、换个安静点的房间都值得。",
        "這一類常見的報告。時間軸無法說明你的會持續多久。有人陪伴、換個安靜點的房間都值得。",
    ),
    "Compounded sedation and deeper drowsiness. GHB suppresses breathing on its own, and added sedation makes that harder to notice.": (
        "镇静叠加，困倦更深。GHB 本身就会抑制呼吸，而额外的镇静会让这一点更难被察觉。",
        "鎮靜疊加，睏倦更深。GHB 本身就會抑制呼吸，而額外的鎮靜會讓這一點更難被察覺。",
    ),
    "Concentration and solvent volume for a solution": (
        "溶液的浓度与溶剂体积",
        "溶液的濃度與溶劑體積",
    ),
    "Confirm Passphrase": ("确认口令", "確認通行碼"),
    "Couldn't decrypt this backup. The passphrase may be wrong, or the file may be damaged.": (
        "无法解密此备份。口令可能有误，或文件已损坏。",
        "無法解密此備份。通行碼可能有誤，或檔案已損毀。",
    ),
    "Course": ("疗程", "療程"),
    "Coverage is incomplete. A missing interaction does not mean there is no risk.": (
        "覆盖并不完整。没有列出相互作用，不代表没有风险。",
        "涵蓋並不完整。沒有列出交互作用，不代表沒有風險。",
    ),
    "DOI": ("DOI", "DOI"),
    "Data Sources & Licenses": ("数据来源与许可", "資料來源與許可"),
    "Database Sources": ("数据库来源", "資料庫來源"),
    "Deliriant": ("谵妄剂", "譫妄劑"),
    "Diazepam equivalent": ("地西泮等效剂量", "地西泮等效劑量"),
    "Display as (e.g. joint)": ("显示为（例如 joint）", "顯示為（例如 joint）"),
    "Do not drive. Impairment outlasts the feeling of being high.": (
        "不要开车。功能受损持续的时间比“嗨”的感觉更长。",
        "不要開車。功能受損持續的時間比「嗨」的感覺更長。",
    ),
    "Dose data": ("剂量数据", "劑量資料"),
    "Draw": ("抽取量", "抽取量"),
    "Drink water and eat something.": ("喝点水，吃点东西。", "喝點水，吃點東西。"),
    "Drink water or an electrolyte drink, in sips.": (
        "小口喝水或电解质饮料。",
        "小口喝水或電解質飲料。",
    ),
    "Drink water, in sips. Eat something light.": (
        "小口喝水。吃点清淡的东西。",
        "小口喝水。吃點清淡的東西。",
    ),
    "Drink water. A dry mouth is an effect of cannabis itself and doesn't by itself mean dehydration.": (
        "喝点水。口干是大麻本身的作用，单凭它并不代表脱水。",
        "喝點水。口乾是大麻本身的作用，單憑它並不代表脫水。",
    ),
    "Duration data": ("持续时间数据", "持續時間資料"),
    "EC50 %@ nM": ("EC50 %@ nM", "EC50 %@ nM"),
    'Each comparison groups your rated days by one factor at a time and counts how often you rated the dose "about right" or more. These describe your entries; they don\'t show that a substance, dose, or timing caused a difference.': (
        "每组对照只按一个因素划分你评过分的日子，统计其中有多少次剂量被评为“和平时差不多”或更强。这些只是在描述你的记录；它们并不说明是某种物质、剂量或时间造成了差异。",
        "每組對照只按一個因素劃分你評過分的日子，統計其中有多少次劑量被評為「和平時差不多」或更強。這些只是在描述你的記錄；它們並不說明是某種物質、劑量或時間造成了差異。",
    ),
    "Each substance page lists which of these supplied each field.": (
        "每个物质页面都会列出各个字段由其中哪个来源提供。",
        "每個物質頁面都會列出各個欄位由其中哪個來源提供。",
    ),
    "Eat light foods: fruit, toast, soup.": (
        "吃点清淡的：水果、吐司、汤。",
        "吃點清淡的：水果、吐司、湯。",
    ),
    "Eat something balanced.": ("吃点营养均衡的东西。", "吃點營養均衡的東西。"),
    "Eat something with salt, protein, and carbs.": (
        "吃点含盐、蛋白质和碳水的东西。",
        "吃點含鹽、蛋白質和碳水的東西。",
    ),
    "Edit Personalization…": ("编辑个性化…", "編輯個人化…"),
    "Effects": (
        "效应",
        "效應",
    ),
    "Encrypt": ("加密", "加密"),
    "Enter Passphrase": ("输入口令", "輸入通行碼"),
    "Enter a vial amount, diluent volume, and target dose.": (
        "请输入瓶内总量、溶剂体积和目标剂量。",
        "請輸入瓶內總量、溶劑體積與目標劑量。",
    ),
    "Estimate active levels over time": ("估算活性水平随时间的变化", "估算活性水平隨時間的變化"),
    "Estimated decline": ("估计的消退", "估計的消退"),
    "Estimated end of effects": ("估计的效果结束", "估計的效果結束"),
    "Estimated onset": ("估计的起效", "估計的起效"),
    "Estimated onset from reference data. How are you feeling?": (
        "根据参考数据估计的起效时间。你现在感觉怎么样？",
        "根據參考資料估計的起效時間。你現在感覺怎麼樣？",
    ),
    "Estimated onset ~%@": ("估计起效约 %@", "估計起效約 %@"),
    "Estimated peak window from reference data. How are you feeling?": (
        "根据参考数据估计的峰值时段。你现在感觉怎么样？",
        "根據參考資料估計的峰值時段。你現在感覺怎麼樣？",
    ),
    "Estimates only. Verify against your product and a clinician.": (
        "仅为估算。请对照你的产品，并向临床医生核实。",
        "僅為估算。請對照你的產品，並向臨床醫師核實。",
    ),
    "European Union Drugs Agency": ("欧盟毒品管理局", "歐盟毒品管理局"),
    "Export Failed": ("导出失败", "匯出失敗"),
    "Exports and backups": ("导出与备份", "匯出與備份"),
    "Feeling bad is a listed effect of this class. It still deserves attention, because Piru can't tell whether a symptom is harmless.": (
        "感觉糟糕是这一类列出的效应。它仍然值得重视，因为 Piru 无法判断一个症状是否无害。",
        "感覺糟糕是這一類列出的效應。它仍然值得重視，因為 Piru 無法判斷一個症狀是否無害。",
    ),
    "Feeling emotionally open, contemplative, or just tired afterwards is commonly reported.": (
        "事后常有人感到情感开放、若有所思，或只是疲惫。",
        "事後常有人感到情感開放、若有所思，或只是疲憊。",
    ),
    "Feeling foggy or unreal for a while afterwards is commonly reported.": (
        "事后常有人会有一段时间感觉昏沉或不真实。",
        "事後常有人會有一段時間感覺昏沉或不真實。",
    ),
    "Feeling foggy, lethargic or mildly irritable afterwards is commonly reported.": (
        "事后常有人感觉昏沉、倦怠或轻微易怒。",
        "事後常有人感覺昏沉、倦怠或輕微易怒。",
    ),
    "Feeling hot and cold is commonly reported. A high temperature that rest and cooling don't bring down is an emergency.": (
        "常有人忽冷忽热。休息和降温都压不下去的高热属于急症。",
        "常有人忽冷忽熱。休息和降溫都壓不下去的高熱屬於急症。",
    ),
    "Feeling less sedated does not establish that memory or coordination are unimpaired. Tolerance to sedation builds faster than tolerance to impairment.": (
        "感觉没那么困，并不能证明记忆或协调性没有受损。对镇静的耐受比对功能受损的耐受形成得更快。",
        "感覺沒那麼睏，並不能證明記憶或協調性沒有受損。對鎮靜的耐受比對功能受損的耐受形成得更快。",
    ),
    "Filters": ("筛选", "篩選"),
    "Find any substance by name or alias.": (
        "按名称或别名查找任意物质。",
        "依名稱或別名尋找任何物質。",
    ),
    "Formula": ("分子式", "分子式"),
    "Freeze": ("冷冻", "冷凍"),
    "Fresh air and gentle light": ("新鲜空气和柔和的光线", "新鮮空氣和柔和的光線"),
    "Gentle massage eases a sore jaw.": ("轻轻按摩能缓解下颌酸痛。", "輕輕按摩能緩解下頜痠痛。"),
    "Group by": ("分组方式", "分組方式"),
    "Half-Life Calculator": ("半衰期计算器", "半衰期計算器"),
    "Half-life": ("半衰期", "半衰期"),
    "h": ("小时", "小時"),
    "modeled at %@": ("按 %@ 建模", "按 %@ 建模"),
    "Have feedback, questions, or want to discuss the app? Join our Discord.": (
        "有反馈、疑问，或想讨论这款应用？加入我们的 Discord。",
        "有回饋、疑問，或想討論這款應用程式？加入我們的 Discord。",
    ),
    "Headaches and fatigue are common.": ("头痛和疲劳很常见。", "頭痛和疲勞很常見。"),
    "Help": ("帮助", "說明"),
    "How long that lasts varies between people, and the kinetics in humans aren't well measured.": (
        "持续多久因人而异，人体中的动力学也没有被很好地测量过。",
        "持續多久因人而異，人體中的動力學也沒有被很好地測量過。",
    ),
    "How you feel depends on what you took, how much, and your own body.": (
        "你的感受取决于你用了什么、用了多少，以及你自己的身体。",
        "你的感受取決於你用了什麼、用了多少，以及你自己的身體。",
    ),
    "If someone is hard to wake or breathing slowly, call emergency services.": (
        "如果有人难以叫醒或呼吸缓慢，请呼叫急救。",
        "如果有人難以叫醒或呼吸緩慢，請呼叫急救。",
    ),
    "If someone is hard to wake, breathing slowly, or has blue lips, call emergency services. Give naloxone if you have it, following its instructions.": (
        "如果有人难以叫醒、呼吸缓慢或嘴唇发紫，请呼叫急救。如果手边有纳洛酮，请按其说明使用。",
        "如果有人難以叫醒、呼吸緩慢或嘴唇發紫，請呼叫急救。如果手邊有納洛酮，請按其說明使用。",
    ),
    "If someone is hard to wake, breathing slowly, or vomiting while drowsy, put them on their side and call emergency services.": (
        "如果有人难以叫醒、呼吸缓慢，或在昏沉中呕吐，请让其侧卧并呼叫急救。",
        "如果有人難以叫醒、呼吸緩慢，或在昏沉中嘔吐，請讓其側臥並呼叫急救。",
    ),
    "If someone is hard to wake, breathing slowly, overheating or having a seizure, call emergency services.": (
        "如果有人难以唤醒、呼吸缓慢、体温过高或癫痫发作，请呼叫急救。",
        "如果有人難以喚醒、呼吸緩慢、體溫過高或癲癇發作，請呼叫急救。",
    ),
    "If the experience was intense: the acute effects of this class are time-limited, and company helps.": (
        "如果体验很强烈：这一类的急性效应是有时限的，有人陪伴会有帮助。",
        "如果體驗很強烈：這一類的急性效應是有時限的，有人陪伴會有幫助。",
    ),
    "If you feel anxious, slow your breathing. Anxiety is a listed effect of this class.": (
        "如果感到焦虑，放慢呼吸。焦虑是这一类列出的效应。",
        "如果感到焦慮，放慢呼吸。焦慮是這一類列出的效應。",
    ),
    "If you feel nauseous, lie on your side.": ("如果感到恶心，请侧卧。", "如果感到噁心，請側臥。"),
    "If you lose this passphrase, the backup can't be recovered. There is no reset.": (
        "如果你丢失此口令，备份将无法恢复。无法重置。",
        "如果你遺失此通行碼，備份將無法還原。無法重設。",
    ),
    "You may think differently about important decisions and emotionally charged messages tomorrow.": (
        "到明天，你对重要决定和带有情绪的消息可能会有不同看法。",
        "到明天，你對重要決定和帶有情緒的訊息可能會有不同看法。",
    ),
    "InChIKey": ("InChIKey", "InChIKey"),
    "Jaw clenching is commonly reported. Something to chew spares your teeth.": (
        "常有人会咬紧下颌。嚼点东西可以保护牙齿。",
        "常有人會咬緊下頜。嚼點東西可以保護牙齒。",
    ),
    "Join Discord": ("加入 Discord", "加入 Discord"),
    "Join the community": ("加入社区", "加入社群"),
    "Just now": ("刚刚", "剛剛"),
    "Ki %@ nM": ("Ki %@ nM", "Ki %@ nM"),
    "Ki ≤ %lld nM": ("Ki ≤ %lld nM", "Ki ≤ %lld nM"),
    "Last Backup": ("上次备份", "上次備份"),
    "Last backup failed: %@": ("上次备份失败：%@", "上次備份失敗：%@"),
    "Lie down even if sleep doesn't come immediately.": (
        "即使一时睡不着，也躺下来。",
        "即使一時睡不著，也躺下來。",
    ),
    "Light movement helps, even a short walk.": (
        "轻度活动有帮助，哪怕只是短短走一走。",
        "輕度活動有幫助，哪怕只是短短走一走。",
    ),
    "Limited human data": (
        "人体数据有限",
        "人體資料有限",
    ),
    "Lingering visual or thought patterns are reported too, and usually fade over hours.": (
        "也有报告提到残留的视觉或思维模式，通常会在数小时内消退。",
        "也有報告提到殘留的視覺或思維模式，通常會在數小時內消退。",
    ),
    "Listed for this class. Piru can't tell what is causing a change in vision or when it ends. Sudden loss of vision or eye pain needs urgent care.": (
        "这一类列出的效应。Piru 无法判断视觉变化的原因或它何时结束。突然失明或眼痛需要紧急就医。",
        "這一類列出的效應。Piru 無法判斷視覺變化的原因或它何時結束。突然失明或眼痛需要緊急就醫。",
    ),
    "Log": ("记录", "記錄"),
    "Low mood after a stimulant is commonly reported. If it turns into thoughts of harming yourself, use the numbers in Get Help.": (
        "兴奋剂之后常有人情绪低落。如果它变成了伤害自己的念头，请使用“获取帮助”里的号码。",
        "興奮劑之後常有人情緒低落。如果它變成了傷害自己的念頭，請使用「取得協助」裡的號碼。",
    ),
    "Low mood, fatigue and emotional sensitivity in the days after are commonly reported.": (
        "之后几天常有人情绪低落、疲劳、情绪敏感。",
        "之後幾天常有人情緒低落、疲勞、情緒敏感。",
    ),
    "Lyophilized powder (vial)": ("冻干粉（药瓶）", "凍乾粉（藥瓶）"),
    "Mechanism": ("作用机制", "作用機制"),
    "Memory and coordination can stay impaired after the sedation lifts.": (
        "镇静感消退后，记忆和协调性仍可能受损。",
        "鎮靜感消退後，記憶和協調性仍可能受損。",
    ),
    "Merge With Current Data": ("与当前数据合并", "與目前資料合併"),
    "Model near zero": ("模型接近零", "模型接近零"),
    "Model reaches zero": ("模型归零", "模型歸零"),
    "Modeled effects end ~%@": ("模型估计效果结束于约 %@", "模型估計效果結束於約 %@"),
    "Modeled effects end ~%@, after most bedtimes.": (
        "模型估计效果结束于约 %@，晚于大多数人的就寝时间。",
        "模型估計效果結束於約 %@，晚於大多數人的就寢時間。",
    ),
    "Modeled level over time": ("模型估计水平随时间变化", "模型估計水平隨時間變化"),
    "scheduled": ("已安排", "已排定"),
    "Modeled levels over time": ("模型估计水平随时间变化", "模型估計水平隨時間變化"),
    "Molar mass": ("摩尔质量", "莫耳質量"),
    "Taking more cannabis to ease the comedown delays it.": (
        "为了缓解药效回落的不适而补服大麻，只会推迟它的到来。",
        "為了緩解藥效回落的不適而補服大麻，只會延後它的到來。",
    ),
    "Taking more of a depressant to ease the morning symptoms delays recovery.": (
        "为了缓解早晨的不适而补服中枢抑制药，会延迟恢复。",
        "為了緩解早晨的不適而補服中樞抑制藥，會延遲恢復。",
    ),
    "Never": ("从不", "從不"),
    "No ads, no analytics, no trackers.": (
        "没有广告，没有分析，没有追踪器。",
        "沒有廣告，沒有分析，沒有追蹤器。",
    ),
    "No bindings match these filters.": (
        "没有符合这些筛选条件的结合数据。",
        "沒有符合這些篩選條件的結合資料。",
    ),
    "No daily limit entered": ("未填写每日上限", "未填寫每日上限"),
    "No iCloud backup was found for this account yet.": (
        "尚未找到此账户的 iCloud 备份。",
        "尚未找到此帳號的 iCloud 備份。",
    ),
    "No interactions found in Piru's database.": (
        "在 Piru 的数据库中未找到相互作用。",
        "在 Piru 的資料庫中未找到交互作用。",
    ),
    "No overlap shown by this model. The interaction may still apply.": (
        "此模型未显示重叠。相互作用仍可能存在。",
        "此模型未顯示重疊。交互作用仍可能存在。",
    ),
    "Not logged: %@ %@": ("未记录：%@ %@", "未記錄：%@ %@"),
    "Nothing active right now": ("当前无活性物质", "目前無活性物質"),
    "Nothing notable in the model": ("模型中没有值得注意的内容", "模型中沒有值得注意的內容"),
    "OTC / Prescription": ("非处方 / 处方", "非處方 / 處方"),
    "On a U-100 syringe": ("U-100 注射器刻度", "U-100 注射器刻度"),
    "Open Source": ("开源", "開源"),
    "Opioids release histamine, and itching is commonly reported. Piru can't tell that from an allergy. Swelling of the mouth or throat, or trouble breathing, is an emergency.": (
        "阿片类会释放组胺，常有人感到瘙痒。Piru 无法把它与过敏区分开。口腔或喉咙肿胀，或呼吸困难，属于急症。",
        "鴉片類會釋放組織胺，常有人感到瘙癢。Piru 無法把它與過敏區分開。口腔或喉嚨腫脹，或呼吸困難，屬於急症。",
    ),
    "Optional dose tiers, in your chosen unit. Leave blank to keep the library values.": (
        "可选剂量分级，使用你选择的单位。留空则保留库中数值。",
        "可選劑量分級，使用你選擇的單位。留空則保留資料庫數值。",
    ),
    "Oral capsule": ("口服胶囊", "口服膠囊"),
    "Over-the-counter": ("非处方", "非處方"),
    "Passphrase": ("口令", "通行碼"),
    "Passphrase backups": ("口令备份", "通行碼備份"),
    "Passphrases don't match yet.": ("两次输入的口令尚不一致。", "兩次輸入的通行碼尚不一致。"),
    "Passphrases match.": ("口令一致。", "通行碼一致。"),
    "Peptide protocol reference": (
        "肽方案参考",
        "胜肽方案參考",
    ),
    "Personalize": ("个性化", "個人化"),
    "Receptor Search": ("受体搜索", "受體搜尋"),
    "Substances by target and binding strength": (
        "按靶点和结合强度查找物质",
        "依標靶和結合強度搜尋物質",
    ),
    "Phenethylamines I Have Known and Loved, Shulgin & Shulgin (1991)": (
        "Phenethylamines I Have Known and Loved，Shulgin & Shulgin (1991)",
        "Phenethylamines I Have Known and Loved，Shulgin & Shulgin (1991)",
    ),
    "Physical activity helps with the fog.": (
        "身体活动有助于驱散昏沉。",
        "身體活動有助於驅散昏沉。",
    ),
    "Piru can't assess heart symptoms. With chest pain, shortness of breath or fainting, call emergency services.": (
        "Piru 无法评估心脏症状。如伴有胸痛、呼吸急促或晕厥，请呼叫急救。",
        "Piru 無法評估心臟症狀。如伴有胸痛、呼吸急促或暈厥，請呼叫急救。",
    ),
    "Piru does not monitor emergencies. If someone is in danger, call your local emergency number.": (
        "Piru 不会监测紧急情况。如果有人处于危险之中，请拨打当地的急救电话。",
        "Piru 不會監測緊急情況。如果有人處於危險之中，請撥打當地的急救電話。",
    ),
    "Piru doesn't establish a safe interval for adding medicines or supplements. MAOIs are the documented danger with this class.": (
        "Piru 无法给出加用药物或补充剂的安全间隔。对这一类来说，有文献记录的危险是 MAOI。",
        "Piru 無法給出加用藥物或補充劑的安全間隔。對這一類來說，有文獻記錄的危險是 MAOI。",
    ),
    "Piru doesn't measure any of this. It describes what sources report for the class.": (
        "Piru 并不测量其中任何一项。它描述的是各来源对这一类的报告。",
        "Piru 並不測量其中任何一項。它描述的是各來源對這一類的報告。",
    ),
    "Piru doesn't measure any of this. It describes what sources report.": (
        "Piru 并不测量其中任何一项。它描述的是各来源的报告。",
        "Piru 並不測量其中任何一項。它描述的是各來源的報告。",
    ),
    "Piru's source code is available under the GNU GPL v3.": (
        "Piru 的源代码以 GNU GPL v3 许可提供。",
        "Piru 的原始碼以 GNU GPL v3 許可提供。",
    ),
    "Popularity": ("热门程度", "熱門程度"),
    "Prescription medication": ("处方药", "處方藥"),
    "Prescription only": ("仅限处方", "僅限處方"),
    "Privacy": ("隐私", "隱私"),
    "Privacy Policy": ("隐私政策", "隱私政策"),
    "Protect from light": ("避光保存", "避光保存"),
    "Protocol: %@": (
        "方案：%@",
        "方案：%@",
    ),
    "Ready-to-inject solution": ("即用型注射溶液", "即用型注射溶液"),
    "Receptor Literature": ("受体文献", "受體文獻"),
    "Receptor target": ("受体靶点", "受體標靶"),
    "Reconstitute with": ("复溶溶剂", "復溶溶劑"),
    "Record what you can now. Piru can't tell what caused a gap or whether the memory returns.": (
        "趁现在把能记的记下来。Piru 无法判断断片的原因，也无法判断记忆是否会回来。",
        "趁現在把能記的記下來。Piru 無法判斷斷片的原因，也無法判斷記憶是否會回來。",
    ),
    "Reference": ("参考文献", "參考文獻"),
    "Reference onset for this route: %lld-%lld minutes.": (
        "该途径的参考起效时间：%lld-%lld 分钟。",
        "該途徑的參考起效時間：%lld-%lld 分鐘。",
    ),
    "Refrigerate (2–8 °C)": ("冷藏（2–8 °C）", "冷藏（2–8 °C）"),
    "Release window": (
        "释放时间窗",
        "釋放時間窗",
    ),
    "Remove %@": ("移除 %@", "移除 %@"),
    "Remove from Favorites": ("取消收藏", "取消收藏"),
    "Replace Everything": ("替换全部", "取代全部"),
    "Report a correction": ("报告更正", "報告更正"),
    "Research / performance compound": (
        "研究/提升表现类化合物",
        "研究／提升表現類化合物",
    ),
    "Reset Personalization": ("重置个性化", "重設個人化"),
    "Rest when you can.": ("能休息的时候就休息。", "能休息的時候就休息。"),
    "Rest with someone nearby if you can.": (
        "可以的话，在有人在旁的情况下休息。",
        "可以的話，在有人在旁的情況下休息。",
    ),
    "Rest with someone nearby. A person who can't be woken needs help, not sleep.": (
        "在有人在旁的情况下休息。叫不醒的人需要的是救助，不是睡眠。",
        "在有人在旁的情況下休息。叫不醒的人需要的是救助，不是睡眠。",
    ),
    "Restore": ("恢复", "還原"),
    "Restore Backup": ("恢复备份", "還原備份"),
    "Restore Complete": ("恢复完成", "還原完成"),
    "Restore Failed": ("恢复失败", "還原失敗"),
    "Results (%lld)": (
        "结果（%lld）",
        "結果（%lld）",
    ),
    "Room temperature": ("室温", "室溫"),
    "SNRIs usually blunt MDMA. It may feel weaker, and the documented harm is taking more to compensate (overheating, heart strain). Case reports don't show serotonin syndrome from this pair alone; MAOIs are the documented danger.": (
        "SNRI 通常会削弱 MDMA。它可能感觉更弱，而有文献记录的危害是为了补偿而多服（过热、心脏负担）。病例报告并未显示仅这一组合就会引起血清素综合征；有文献记录的危险是 MAOI。",
        "SNRI 通常會削弱 MDMA。它可能感覺更弱，而有文獻記錄的危害是為了補償而多服（過熱、心臟負擔）。病例報告並未顯示僅這一組合就會引起血清素症候群；有文獻記錄的危險是 MAOI。",
    ),
    "SSRIs usually blunt MDMA. It may feel much weaker, and the documented harm is taking more to compensate (overheating, heart strain). Case reports don't show serotonin syndrome from this pair alone; MAOIs are the documented danger.": (
        "SSRI 通常会削弱 MDMA。它可能感觉弱得多，而有文献记录的危害是为了补偿而多服（过热、心脏负担）。病例报告并未显示仅这一组合就会引起血清素综合征；有文献记录的危险是 MAOI。",
        "SSRI 通常會削弱 MDMA。它可能感覺弱得多，而有文獻記錄的危害是為了補償而多服（過熱、心臟負擔）。病例報告並未顯示僅這一組合就會引起血清素症候群；有文獻記錄的危險是 MAOI。",
    ),
    "Schedule %@ (controlled)": ("%@ 类管制药物", "%@ 類管制藥物"),
    "Search Substances": ("搜索物质", "搜尋物質"),
    "Seeing things that aren't there is listed for this class. If you can't tell what is real, get someone with you. Piru can't predict when it ends.": (
        "看到并不存在的东西是这一类列出的效应。如果你分不清什么是真的，找个人陪着你。Piru 无法预测它何时结束。",
        "看到並不存在的東西是這一類列出的效應。如果你分不清什麼是真的，找個人陪著你。Piru 無法預測它何時結束。",
    ),
    "Sequence": ("氨基酸序列", "胺基酸序列"),
    "Set a Passphrase": ("设置口令", "設定通行碼"),
    "Short-term memory gaps are commonly reported. Piru can't tell what caused one.": (
        "常有人出现短期记忆断片。Piru 无法判断它的原因。",
        "常有人出現短期記憶斷片。Piru 無法判斷它的原因。",
    ),
    'Shown everywhere in place of "%@". Leave blank to keep the original name. Your dose history is unaffected.': (
        "在所有位置代替“%@”显示。留空则保留原名称。你的剂量记录不受影响。",
        "在所有位置代替「%@」顯示。留空則保留原名稱。你的劑量記錄不受影響。",
    ),
    "Shows the model estimate for your last dose": (
        "显示模型对你上一剂的估计",
        "顯示模型對你上一劑的估計",
    ),
    "Sign in to iCloud and turn on iCloud Drive to enable automatic encrypted backups.": (
        "登录 iCloud 并开启 iCloud 云盘以启用自动加密备份。",
        "登入 iCloud 並開啟 iCloud 雲碟以啟用自動加密備份。",
    ),
    "Sip rather than gulp, and favor electrolytes. Over-drinking water is its own danger with this class. More is not safer.": (
        "小口喝，别大口灌，并优先选含电解质的饮品。对这一类来说，饮水过量本身就是一种危险。喝得更多并不更安全。",
        "小口喝，別大口灌，並優先選含電解質的飲品。對這一類來說，飲水過量本身就是一種危險。喝得更多並不更安全。",
    ),
    "Sleep may be disrupted tonight.": ("今晚的睡眠可能会受到干扰。", "今晚的睡眠可能會受到干擾。"),
    "Slow-release implant": ("缓释植入剂", "緩釋植入劑"),
    "Small sips once it settles. Vomiting while very drowsy is an emergency. Stay on your side and get help.": (
        "等它平息后小口喝水。在非常昏沉时呕吐属于急症。保持侧卧并寻求帮助。",
        "等它平息後小口喝水。在非常昏沉時嘔吐屬於急症。保持側臥並尋求協助。",
    ),
    "Some reference text was drafted with AI assistance and reviewed before publication. AI output is not treated as evidence. Quantitative and safety-critical claims are checked against identified sources, which are listed on each substance page.": (
        "部分参考文字由 AI 辅助起草，并在发布前经过审阅。AI 的输出不被当作证据。定量的和与安全相关的说法都会对照已标明的来源进行核对，这些来源列在每个物质页面上。",
        "部分參考文字由 AI 輔助起草，並在發布前經過審閱。AI 的輸出不被當作證據。定量的和與安全相關的說法都會對照已標明的來源進行核對，這些來源列在每個物質頁面上。",
    ),
    "Something to chew eases a tight jaw.": (
        "嚼点东西能缓解紧绷的下颌。",
        "嚼點東西能緩解緊繃的下頜。",
    ),
    "Sort": ("排序", "排序"),
    "Stable ~%@ days once reconstituted": ("复溶后约可稳定 %@ 天", "復溶後約可穩定 %@ 天"),
    "Start Live Activity": ("开启实时活动", "開啟即時動態"),
    "Stay somewhere calm and safe.": ("待在平静、安全的地方。", "待在平靜、安全的地方。"),
    "Stay with someone, or let someone know to check on you. Heavy snoring or gurgling in sleep is a warning sign, not rest.": (
        "和别人待在一起，或者让人知道要来看看你。睡眠中鼾声很重或有咕噜声是警示信号，不是在休息。",
        "和別人待在一起，或者讓人知道要來看看你。睡眠中鼾聲很重或有咕嚕聲是警示訊號，不是在休息。",
    ),
    "Stop Live Activity": ("停止实时活动", "停止即時動態"),
    "Strong encryption": ("强加密", "強加密"),
    "Supplied as": ("供应形式", "供應形式"),
    "TCAs typically blunt MDMA rather than potentiating it, which can prompt redosing; the main risk is added strain on heart rate and blood pressure.": (
        "TCA 通常会削弱而不是增强 MDMA，这会让人服用更多；更大的问题是对心率和血压的额外负担。",
        "TCA 通常會削弱而不是增強 MDMA，這會讓人服用更多；更大的問題是對心率和血壓的額外負擔。",
    ),
    "Taking more in reaction to the rebound reinforces the cycle.": (
        "因为反跳就再服，会强化这个循环。",
        "因為反跳就再服，會強化這個循環。",
    ),
    "Taking more within the same session adds to what is still active.": (
        "在同一场次中再服，会叠加到仍在起效的部分上。",
        "在同一場次中再服，會疊加到仍在起效的部分上。",
    ),
    "Target dose": ("目标剂量", "目標劑量"),
    "The Endocrine Society and WPATH SOC8 range for masculinizing testosterone. Your clinician's or lab's range comes first.": (
        "内分泌学会和 WPATH SOC8 针对男性化睾酮的范围。以你的临床医生或化验报告给出的范围为准。",
        "內分泌學會和 WPATH SOC8 針對男性化睪固酮的範圍。以你的臨床醫生或檢驗報告給出的範圍為準。",
    ),
    "The fog is reported to clear over hours. If it doesn't, seek medical help.": (
        "有人报告这种迷糊感会在数小时内消退。如果没有消退，请就医。",
        "有人報告這種迷糊感會在數小時內消退。如果沒有消退，請就醫。",
    ),
    "Large reviews do not support the traditional contraindication for this pairing. Both agents still strain the heart.": (
        "过去那条“绝不可混用”的警告依据很少：大型综述并未发现它所预言的危害。两者仍然都会给心脏增加负担。",
        "過去那條「絕不可混用」的警告依據很少：大型綜述並未發現它所預言的危害。兩者仍然都會給心臟增加負擔。",
    ),
    "The protocol below reflects community or investigational use, not validated human dosing or medical advice. Many of these compounds are WADA-prohibited and lack human safety data.": (
        "下方方案反映社区或试验性用途，并非经过验证的人体剂量或医疗建议。其中许多化合物被 WADA 禁用，且缺乏人体安全数据。",
        "下方方案反映社群或試驗性用途，並非經過驗證的人體劑量或醫療建議。其中許多化合物被 WADA 禁用，且缺乏人體安全資料。",
    ),
    "This class can stop memories forming while it is active. What you write down now is the record.": (
        "这一类在起效期间可能阻止记忆形成。你现在写下的就是记录。",
        "這一類在起效期間可能阻止記憶形成。你現在寫下的就是記錄。",
    ),
    "This class raises body temperature. Feeling very hot, confused or rigid is an emergency. Cool down and call for help.": (
        "这一类会升高体温。感觉非常热、意识混乱或肌肉僵直属于急症。降温并呼叫救助。",
        "這一類會升高體溫。感覺非常熱、意識混亂或肌肉僵直屬於急症。降溫並呼叫救助。",
    ),
    "This compound has no validated human dose data. The information below is for reference only, with primary literature in the linked sources. Do not extrapolate doses from related compounds.": (
        "该化合物没有经过验证的人体剂量数据。以下信息仅供参考，原始文献见所链接的来源。请勿根据相关化合物推算剂量。",
        "該化合物沒有經過驗證的人體劑量資料。以下資訊僅供參考，原始文獻見所連結的來源。請勿根據相關化合物推算劑量。",
    ),
    "This file is too large to be a Piru backup.": (
        "此文件太大，不是有效的 Piru 备份。",
        "此檔案太大，不是有效的 Piru 備份。",
    ),
    "This file isn't a valid Piru backup.": (
        "此文件不是有效的 Piru 备份。",
        "此檔案不是有效的 Piru 備份。",
    ),
    "Titration": ("剂量滴定", "劑量滴定"),
    "Today": ("今天", "今天"),
    "Tolerance drops quickly after a break. A dose you handled before is the documented cause of many overdoses.": (
        "停用一段时间后耐受会迅速下降。以前承受得住的剂量，是许多过量事件有文献记录的原因。",
        "停用一段時間後耐受會迅速下降。以前承受得住的劑量，是許多過量事件有文獻記錄的原因。",
    ),
    "Too short. Use at least %lld characters.": (
        "太短了。请至少使用 %lld 个字符。",
        "太短了。請至少使用 %lld 個字元。",
    ),
    "Topical formulation": ("外用制剂", "外用製劑"),
    "Tracking started.": ("已开始追踪。", "已開始追蹤。"),
    "Tryptamines I Have Known and Loved, Shulgin & Shulgin (1997)": (
        "Tryptamines I Have Known and Loved，Shulgin & Shulgin (1997)",
        "Tryptamines I Have Known and Loved，Shulgin & Shulgin (1997)",
    ),
    "Combining two sleep-promoting drugs increases next-day sedation, fall risk, and impaired coordination. Prescribing labels warn against combining with other CNS depressants.": (
        "叠加两种助眠药会增加次日镇静、跌倒风险和协调性受损。说明书对与其他中枢抑制剂合用提出了警示。",
        "疊加兩種助眠藥會增加隔日鎮靜、跌倒風險和協調性受損。藥品仿單對與其他中樞抑制劑併用提出了警示。",
    ),
    "Typical protocol": ("典型方案", "典型方案"),
    "Unknown": ("未知", "未知"),
    "Use at least %lld characters. A phrase of several words is stronger and easier to remember than a short password.": (
        "请至少使用 %lld 个字符。由多个单词组成的短语比短密码更安全，也更容易记住。",
        "請至少使用 %lld 個字元。由多個單字組成的片語比短密碼更安全，也更容易記住。",
    ),
    "Values are modeled body content in the dose's units.": (
        "数值是模型估计的体内含量，以该剂量的单位表示。",
        "數值是模型估計的體內含量，以該劑量的單位表示。",
    ),
    "Vial amount": ("瓶内总量", "瓶內總量"),
    "WHO Expert Committee on Drug Dependence": (
        "世界卫生组织药物依赖性专家委员会",
        "世界衛生組織藥物依賴性專家委員會",
    ),
    "What the model estimates is still active": (
        "模型估计仍在活跃的内容",
        "模型估計仍在活躍的內容",
    ),
    "You don't have to do this alone. Help is one tap away.": (
        "你不必独自面对，轻点一下即可获得帮助。",
        "你不必獨自面對，點一下即可取得協助。",
    ),
    "Your Notes": ("你的备注", "你的備註"),
    "Your backup was restored.": ("你的备份已恢复。", "你的備份已還原。"),
    "Your journal": (
        "你的日记",
        "你的日記",
    ),
    "amount": ("数量", "數量"),
    "dailymed.nlm.nih.gov · NLM/FDA Drug Label Database": (
        "dailymed.nlm.nih.gov · NLM/FDA 药品说明书数据库",
        "dailymed.nlm.nih.gov · NLM/FDA 藥品仿單資料庫",
    ),
    "drug.community": ("drug.community", "drug.community"),
    "est. %@ %@ active · %@ ago": (
        "估计体内有 %@ %@ · %@ 前",
        "估計體內有 %@ %@ · %@ 前",
    ),
    "estimated %@ %@ active, last dose %@ ago": (
        "估计体内有 %@ %@，上一剂在 %@ 前",
        "估計體內有 %@ %@，上一劑在 %@ 前",
    ),
    "freeodwiki.org": ("freeodwiki.org", "freeodwiki.org"),
    "github.com/Di-lemma/SubFxOnEx · subjective-effects ontology": (
        "github.com/Di-lemma/SubFxOnEx · 主观效应本体",
        "github.com/Di-lemma/SubFxOnEx · 主觀效應本體",
    ),
    "iCloud Drive isn't available. Check that you're signed in to iCloud and that iCloud Drive is on.": (
        "iCloud 云盘不可用。请确认你已登录 iCloud 并已开启 iCloud 云盘。",
        "iCloud 雲碟無法使用。請確認你已登入 iCloud 並已開啟 iCloud 雲碟。",
    ),
    "just now": ("刚刚", "剛剛"),
    "minutes": ("分钟", "分鐘"),
    "modeled in body": ("模型估计体内含量", "模型估計體內含量"),
    "open.fda.gov · National Drug Code directory": (
        "open.fda.gov · 国家药品代码（NDC）目录",
        "open.fda.gov · 國家藥品代碼（NDC）目錄",
    ),
    "psychonautwiki.org": ("psychonautwiki.org", "psychonautwiki.org"),
    "pubchem.ncbi.nlm.nih.gov · National Library of Medicine": (
        "pubchem.ncbi.nlm.nih.gov · 美国国家医学图书馆",
        "pubchem.ncbi.nlm.nih.gov · 美國國家醫學圖書館",
    ),
    "pubmed.ncbi.nlm.nih.gov": ("pubmed.ncbi.nlm.nih.gov", "pubmed.ncbi.nlm.nih.gov"),
    "tripsit.me": ("tripsit.me", "tripsit.me"),
    "wikidata.org": ("wikidata.org", "wikidata.org"),
    "· DOI": ("· DOI", "· DOI"),
    "· PMID %lld": ("· PMID %lld", "· PMID %lld"),
    "≈ %@ MME": ("≈ %@ MME", "≈ %@ MME"),
    # Screen names, the modeled-tolerance wording, the license and privacy copy,
    # and the sources described as community databases.
    "%@ mg %@": ("%@ mg %@", "%@ mg %@"),
    "%@ · modeled (%@).": ("%@ · 模型推算（%@）。", "%@ · 模型推算（%@）。"),
    "%lld percent, modeled": ("百分之 %lld，模型推算", "百分之 %lld，模型推算"),
    "A fast within-session fade, plus a modest, slower shift with heavy use. The effect on the heart fades far less than the felt effect.": (
        "场次内的快速衰减，加上重度使用时幅度不大、更慢的变化。对心脏的作用衰减远小于主观感受到的作用。",
        "場次內的快速衰減，加上重度使用時幅度不大、更慢的變化。對心臟的作用衰減遠小於主觀感受到的作用。",
    ),
    "A record and a model, not medical advice. Exposure uses published equivalents where they exist, and the substance's typical dose otherwise.": (
        "这是一份记录和一个模型，不是医疗建议。暴露量在有已发表等效换算时采用该换算，否则采用该物质的典型剂量。",
        "這是一份紀錄和一個模型，不是醫療建議。暴露量在有已發表等效換算時採用該換算，否則採用該物質的典型劑量。",
    ),
    "Added drowsiness and next-day grogginess, with more fall and coordination risk. The labels warn about combining with other CNS depressants, opioids included.": (
        "会更困倦、次日更昏沉，跌倒和协调性风险也更高。说明书警告不要与包括阿片类在内的其他中枢神经抑制剂合用。",
        "會更睏倦、隔日更昏沉，跌倒和協調性風險也更高。藥品仿單警告不要與包括鴉片類在內的其他中樞神經抑制劑併用。",
    ),
    "Additive sedation and next-day grogginess. More drowsiness, dizziness, and fall risk.": (
        "镇静与次日昏沉相叠加。更困、更晕，跌倒风险更高。",
        "鎮靜與次日昏沉相疊加。更睏、更暈，跌倒風險更高。",
    ),
    "Additive sedation and further drops in blood pressure. Stronger drowsiness and dizziness.": (
        "镇静叠加，血压进一步降低。困倦和头晕更强。",
        "鎮靜疊加，血壓進一步降低。睏倦和頭暈更強。",
    ),
    "After a break or in a new setting, tolerance drops. A dose that felt fine before can stop your breathing.": (
        "停用一段时间后，或换了环境，耐受会下降。以前没事的剂量可能让你停止呼吸。",
        "停用一段時間後，或換了環境，耐受會下降。以前沒事的劑量可能讓你停止呼吸。",
    ),
    "After regular use, stopping abruptly can be dangerous.": (
        "规律使用后，突然停用可能有危险。",
        "規律使用後，突然停用可能有危險。",
    ),
    "Barely builds tolerance; stopping suddenly can make heart rate and blood pressure rebound.": (
        "几乎不产生耐受；突然停用可能让心率和血压反弹。",
        "幾乎不產生耐受；突然停用可能讓心率和血壓反彈。",
    ),
    "Biomedical literature index.": ("生物医学文献索引。", "生物醫學文獻索引。"),
    "Both cause drowsiness, so next-day sedation and grogginess add up.": (
        "两者都会引起困倦，因此次日的镇静和昏沉会叠加。",
        "兩者都會引起睏倦，因此次日的鎮靜和昏沉會疊加。",
    ),
    "CDC excludes buprenorphine from MME.": (
        "CDC 未将丁丙诺啡纳入 MME。",
        "CDC 未將丁基原啡因納入 MME。",
    ),
    "Chinese-language community wiki.": ("中文社区维基。", "中文社群維基。"),
    "Commonly reported with this class. A severe tremor, or one that comes with confusion or a high temperature, is a reason to get help now.": (
        "该类药物常有这种报告。严重的震颤，或伴随意识混乱、高热的震颤，应当立刻求助。",
        "該類藥物常有這種回報。嚴重的顫抖，或伴隨意識混亂、高燒的顫抖，應當立刻求助。",
    ),
    "Community database.": ("社区数据库。", "社群資料庫。"),
    "Additive sedation, dizziness, and slowed breathing. Gabapentinoids warn of serious respiratory depression when combined with other CNS depressants.": (
        "镇静、头晕和呼吸减慢叠加。加巴喷丁类药物说明书警示与其他中枢神经抑制剂合用可引发严重呼吸抑制。",
        "鎮靜、頭暈與呼吸減慢疊加。加巴噴丁類藥物仿單警示與其他中樞神經抑制劑併用可能導致嚴重呼吸抑制。",
    ),
    "Community encyclopedia.": ("社区百科。", "社群百科。"),
    "Content outside those licenses (quotations from published books, manufacturers' label text, and figures from reference tables) belongs to its owners, and is shown for reference under their terms. Piru makes no claim to the correctness of any source.": (
        "这些许可之外的内容（引自出版书籍的段落、生产商的说明书文本、参考表格中的数值）归其所有者所有，并按其条款在此供参考。Piru 不对任何来源的正确性作任何主张。",
        "這些授權之外的內容（引自出版書籍的段落、製造商的藥品仿單文字、參考表格中的數值）歸其所有者所有，並依其條款在此供參考。Piru 不對任何來源的正確性作任何主張。",
    ),
    "Data from dose.wiki, Wikidata and openFDA.": (
        "数据来自 dose.wiki、Wikidata 和 openFDA。",
        "資料來自 dose.wiki、Wikidata 和 openFDA。",
    ),
    "Data from published literature, product labels, and community databases, provided as is and without warranty. Not medical advice.": (
        "数据来自已发表文献、产品说明书和社区数据库，按原样提供，不附带任何保证。不是医疗建议。",
        "資料來自已發表文獻、藥品仿單和社群資料庫，依原樣提供，不附帶任何保證。不是醫療建議。",
    ),
    "Diazepam Equivalence": ("地西泮等效量", "地西泮等效量"),
    "Dosing shown reflects published or community protocols, not medical advice. Peptides are injected from reconstituted powder; handle and store it as noted below.": (
        "此处所示剂量反映的是已发表或社区的方案，不是医疗建议。肽类由复溶的粉末注射；请按下文说明处理和储存。",
        "此處所示劑量反映的是已發表或社群的方案，不是醫療建議。胜肽由復溶的粉末注射；請按下文說明處理和儲存。",
    ),
    "Each substance page names the source of each field. Text from PsychonautWiki and FreeOD Wiki is used under CC BY-SA 4.0, edited and merged with other sources, and remains available under that license.": (
        "每个物质页面都会标明每个字段的来源。来自 PsychonautWiki 和 FreeOD Wiki 的文本依 CC BY-SA 4.0 使用，经编辑并与其他来源合并，并继续依该许可提供。",
        "每個物質頁面都會標明每個欄位的來源。來自 PsychonautWiki 和 FreeOD Wiki 的文字依 CC BY-SA 4.0 使用，經編輯並與其他來源合併，並繼續依該授權提供。",
    ),
    "Encrypted exports turn your passphrase into a key with 600,000 rounds of PBKDF2. Piru keeps no copy of the passphrase and cannot recover it. Plain exports are unencrypted.": (
        "加密导出会用 600,000 轮 PBKDF2 把你的口令转换成密钥。Piru 不保存口令的副本，也无法找回。普通导出不加密。",
        "加密匯出會用 600,000 輪 PBKDF2 把你的通行碼轉換成金鑰。Piru 不儲存通行碼的副本，也無法找回。一般匯出不加密。",
    ),
    "European Union agency publications.": ("欧盟机构出版物。", "歐盟機構出版品。"),
    "Expert committee reviews.": ("专家委员会评审。", "專家委員會審查。"),
    "Export sessions and journal summaries": (
        "导出场次和日记摘要",
        "匯出場次和日記摘要",
    ),
    "GRDB.swift. Copyright © Gwendal Roué.": (
        "GRDB.swift。版权所有 © Gwendal Roué。",
        "GRDB.swift。版權所有 © Gwendal Roué。",
    ),
    "Help is available through the numbers in Get Help.": (
        "可以通过“获取帮助”中的电话号码求助。",
        "可以透過「取得協助」中的電話號碼求助。",
    ),
    "How Modeled Tolerance Works": ("模型推算耐受的原理", "模型推算耐受的原理"),
    "How much is estimated to be in your body, using only data from this session.": (
        "仅用本场次的数据估算出的体内存量。",
        "僅用本場次的資料估算出的體內存量。",
    ),
    "If you have been drinking heavily and daily for weeks, stopping abruptly can be dangerous. Seizures and delirium tremens peak 2–4 days after the last drink.": (
        "如果你已经连续数周每日大量饮酒，突然停酒可能有危险。癫痫发作和震颤谵妄在最后一次饮酒后 2–4 天达到高峰。",
        "如果你已經連續數週每日大量飲酒，突然停酒可能有危險。癲癇發作和震顫譫妄在最後一次飲酒後 2–4 天達到高峰。",
    ),
    "Journal Summary": (
        "日记摘要",
        "日記摘要",
    ),
    "Licenses": ("许可", "授權"),
    "Logged, but the model has no data for these, so they are left out: %@.": (
        "已记录，但模型没有这些的数据，因此未计入：%@。",
        "已記錄，但模型沒有這些的資料，因此未計入：%@。",
    ),
    "Methadone's half-life is long and variable, and its effect on breathing peaks later than its pain relief. CDC publishes a single population factor for it; Piru shows no figure.": (
        "美沙酮的半衰期长且变异大，它对呼吸的作用峰值晚于镇痛的峰值。CDC 只为它发布了一个群体换算系数；Piru 不显示数值。",
        "美沙冬的半衰期長且變異大，它對呼吸的作用峰值晚於止痛的峰值。CDC 只為它發布了一個族群換算係數；Piru 不顯示數值。",
    ),
    "Modeled Tolerance": ("模型推算耐受", "模型推算耐受"),
    "Modeled Tolerance & Receptors": ("模型推算耐受与受体", "模型推算耐受與受體"),
    "Modeled combined load across your logged GABAergics, relative to your recent peak.": (
        "你记录的 GABA 能物质的模型推算合并负荷，相对于你近期的峰值。",
        "你記錄的 GABA 能物質的模型推算合併負荷，相對於你近期的峰值。",
    ),
    "Modeled combined load relative to your recent peak, about %lld percent now.": (
        "相对于你近期峰值的模型推算合并负荷，现在约为百分之 %lld。",
        "相對於你近期峰值的模型推算合併負荷，目前約為百分之 %lld。",
    ),
    "Modeled from receptor occupancy · %@.": (
        "由受体占有率模型推算 · %@。",
        "由受體佔有率模型推算 · %@。",
    ),
    "Modeled receptor load": ("模型推算受体负荷", "模型推算受體負荷"),
    "Modeled tolerance": ("模型推算耐受", "模型推算耐受"),
    "Modeled tolerance over time": ("模型推算耐受随时间的变化", "模型推算耐受隨時間的變化"),
    "No dosing is shown here. What follows is for recognition and reference only.": (
        "此处不显示剂量。以下内容仅供辨识和参考。",
        "此處不顯示劑量。以下內容僅供辨識和參考。",
    ),
    "Not modeled": ("未纳入模型", "未納入模型"),
    "Nothing in Piru encourages or facilitates the use, acquisition or possession of any substance, and you alone are responsible for complying with the laws that apply to you. Piru is for adults 18 and over. Use of Piru is subject to the Terms of Use.": (
        "Piru 中没有任何内容鼓励或便利任何物质的使用、获取或持有，遵守适用于你的法律完全由你自己负责。Piru 供 18 岁及以上的成年人使用。使用 Piru 须遵守《使用条款》。",
        "Piru 中沒有任何內容鼓勵或便利任何物質的使用、取得或持有，遵守適用於你的法律完全由你自己負責。Piru 供 18 歲及以上的成年人使用。使用 Piru 須遵守《使用條款》。",
    ),
    "Open chemistry database.": ("开放化学数据库。", "開放化學資料庫。"),
    "Open knowledge base.": ("开放知识库。", "開放知識庫。"),
    "Other sources are listed above under their own terms, and each substance page names the source of each field.": (
        "其他来源已在上方按各自条款列出，每个物质页面也会标明每个字段的来源。",
        "其他來源已在上方按各自條款列出，每個物質頁面也會標明每個欄位的來源。",
    ),
    "Piru can't tell temporary confusion from a serious symptom. Confusion that deepens, or comes with a high temperature, is a reason to get help now.": (
        "Piru 无法判断意识混乱是一时的不适还是严重症状。不断加重的意识混乱，或伴随高热时，应当立刻求助。",
        "Piru 無法判斷意識混亂是一時的不適還是嚴重症狀。不斷加重的意識混亂，或伴隨高燒時，應當立刻求助。",
    ),
    "Piru's source code.": ("Piru 的源代码。", "Piru 的原始碼。"),
    "Reference content is compiled from third-party, community and curated sources and may be incomplete, outdated or wrong. Every curve, level and estimate is an illustrative model, not a measurement.": (
        "参考内容汇编自第三方、社区和人工整理的来源，可能不完整、已过时或有误。每一条曲线、每一个水平和每一项估算都是示意性的模型，不是测量值。",
        "參考內容彙編自第三方、社群和人工整理的來源，可能不完整、已過時或有誤。每一條曲線、每一個水平和每一項估算都是示意性的模型，不是測量值。",
    ),
    "Reference only": ("仅供参考", "僅供參考"),
    "Reference text by Alexander and Ann Shulgin.": (
        "参考文本由 Alexander 和 Ann Shulgin 撰写。",
        "參考文字由 Alexander 和 Ann Shulgin 撰寫。",
    ),
    "Regular use over weeks builds physical dependence. Stopping abruptly can be dangerous even if you don't feel tolerant.": (
        "连续数周规律使用会形成躯体依赖。即使你感觉不到耐受，突然停用也可能有危险。",
        "連續數週規律使用會形成生理依賴。即使你感覺不到耐受，突然停用也可能有危險。",
    ),
    "Repeated vomiting that only hot showers relieve is a recognized syndrome.": (
        "反复呕吐、且只有热水澡能缓解，是一种已被认识的综合征。",
        "反覆嘔吐、且只有熱水澡能緩解，是一種已被認識的症候群。",
    ),
    "Risk of fatal serotonin syndrome. MAOIs block the enzyme that clears the serotonin an empathogen releases.": (
        "有致命的血清素综合征风险。MAOI 会阻断清除共情剂所释放血清素的酶。",
        "有致命的血清素症候群風險。MAOI 會阻斷清除共情劑所釋放血清素的酵素。",
    ),
    "Serotonin syndrome, potentially fatal. MAOIs block the enzyme that clears serotonin.": (
        "血清素综合征，可能致命。MAOI 会阻断清除血清素的酶。",
        "血清素症候群，可能致命。MAOI 會阻斷清除血清素的酵素。",
    ),
    "Serotonin syndrome, potentially fatal. The labels require a washout of weeks between them.": (
        "血清素综合征，可能致命。说明书要求两者之间有数周的洗脱期。",
        "血清素症候群，可能致命。藥品仿單要求兩者之間有數週的沖洗期。",
    ),
    "Shows your body weight, heart rate, blood pressure and workouts from Health alongside your journal. Change what Piru can see in the Health app's settings.": (
        "把“健康”中的体重、心率、血压和锻炼与你的日记并排显示。可在“健康”App 的设置中更改 Piru 能看到的内容。",
        "把「健康」中的體重、心率、血壓和體能訓練與你的日記並排顯示。可在「健康」App 的設定中更改 Piru 能看到的內容。",
    ),
    "Shows your heart rate and blood pressure on each session's timeline. If something didn't connect (blood pressure especially, which iOS doesn't always prompt for), open **Settings ▸ Privacy & Security ▸ Health ▸ Piru** and turn it on there.": (
        "在每个场次的时间线上显示你的心率和血压。如果有项目没连上（尤其是血压，iOS 并不总会为它弹出询问），请打开 **设置 ▸ 隐私与安全性 ▸ 健康 ▸ Piru**，在那里开启。",
        "在每個場次的時間軸上顯示你的心率和血壓。如果有項目沒連上（尤其是血壓，iOS 並不總會為它跳出詢問），請開啟 **設定 ▸ 隱私權與安全性 ▸ 健康 ▸ Piru**，在那裡開啟。",
    ),
    "Stopping a beta-blocker abruptly after regular use can make heart rate and blood pressure rebound.": (
        "规律使用后突然停用 β 受体阻滞剂，可能让心率和血压反弹。",
        "規律使用後突然停用 β 阻斷劑，可能讓心率和血壓反彈。",
    ),
    "Stopping an α₂-agonist abruptly after regular use can make blood pressure rebound.": (
        "规律使用后突然停用 α₂ 激动剂，可能让血压反弹。",
        "規律使用後突然停用 α₂ 促效劑，可能讓血壓反彈。",
    ),
    "Stopping the clonidine-type drug suddenly while on a beta-blocker can spike blood pressure to dangerous levels.": (
        "在使用 β 受体阻滞剂期间突然停用可乐定类药物，可能让血压飙升到危险水平。",
        "在使用 β 阻斷劑期間突然停用可樂定類藥物，可能讓血壓飆升到危險水準。",
    ),
    "Off until you turn it on. Your journal is encrypted on this device before it's uploaded. The key stays in your iCloud Keychain or comes from your passphrase, so neither Apple nor Piru can read it.": (
        "默认关闭，由你决定是否开启。日记会先在本设备上加密，然后才上传。密钥只保存在你的 iCloud 钥匙串中，或由你的备份口令生成，因此 Apple 和 Piru 都无法读取。",
        "預設關閉，由你決定是否開啟。日記會先在本裝置上加密，然後才上傳。金鑰只儲存在你的 iCloud 鑰匙圈中，或由你的備份通行碼產生，因此 Apple 和 Piru 都無法讀取。",
    ),
    "Strong and fast: a repeat exposure soon after has much less effect. Resets within a few days.": (
        "又强又快：不久之后再次接触，效果会弱得多。几天内恢复。",
        "又強又快：不久之後再次接觸，效果會弱得多。幾天內恢復。",
    ),
    "Subjective-effects vocabulary.": ("主观效应词表。", "主觀效應詞表。"),
    "Terms of Use": ("使用条款", "使用條款"),
    "Text from PsychonautWiki and FreeOD Wiki, as edited and merged in Piru.": (
        "来自 PsychonautWiki 和 FreeOD Wiki 的文本，经 Piru 编辑并合并。",
        "來自 PsychonautWiki 和 FreeOD Wiki 的文字，經 Piru 編輯並合併。",
    ),
    "The SubFxOnEx effects vocabulary. Copyright © Di-lemma.": (
        "SubFxOnEx 效应词表。版权所有 © Di-lemma。",
        "SubFxOnEx 效應詞表。版權所有 © Di-lemma。",
    ),
    "Tolerance plus physical dependence; stopping abruptly after heavy regular use can be dangerous.": (
        "既有耐受，也有躯体依赖；长期大量规律使用后突然停用可能有危险。",
        "既有耐受，也有生理依賴；長期大量規律使用後突然停用可能有危險。",
    ),
    "Transdermal fentanyl is dosed in micrograms per hour, a rate rather than a mass, so it has no figure in this mg-based table.": (
        "透皮芬太尼按每小时微克计量，是速率而不是质量，因此在这张以 mg 为基准的表格中没有数值。",
        "經皮吩坦尼按每小時微克計量，是速率而不是質量，因此在這張以 mg 為基準的表格中沒有數值。",
    ),
    "U.S. government open data.": ("美国政府开放数据。", "美國政府開放資料。"),
    "U.S. product label database. Label text is written by each manufacturer.": (
        "美国产品说明书数据库。说明书文本由各生产商撰写。",
        "美國藥品仿單資料庫。仿單文字由各製造商撰寫。",
    ),
    "Used only when you connect it, for display beside your journal.": (
        "仅在你连接之后使用，用于在你的日记旁显示。",
        "僅在你連接之後使用，用於在你的日記旁顯示。",
    ),
    "Water reminders timed from your entry.": (
        "以你的记录时间为起点的饮水提醒。",
        "以你的記錄時間為起點的喝水提醒。",
    ),
    "With daily phenibut or F-phenibut, dependence develops within weeks and withdrawal can be protracted.": (
        "每日使用菲尼布特或 F-菲尼布特，数周内就会形成依赖，戒断可能迁延很久。",
        "每日使用菲尼布特或 F-菲尼布特，數週內就會形成依賴，戒斷可能遷延很久。",
    ),
    "Your entries, your meds and dose trends, as one document": (
        "你的记录、用药和剂量趋势，汇总为一份文档",
        "你的記錄、用藥和劑量趨勢，彙整為一份文件",
    ),
    "substance.wiki": ("substance.wiki", "substance.wiki"),
    "swift-collections and swift-async-algorithms. Copyright © Apple Inc. and the Swift project authors.": (
        "swift-collections 和 swift-async-algorithms。版权所有 © Apple Inc. 和 Swift 项目作者。",
        "swift-collections 和 swift-async-algorithms。版權所有 © Apple Inc. 和 Swift 專案作者。",
    ),
    "Discard Entries": ("放弃记录", "捨棄記錄"),
    # Split view: closing a record with unsaved edits.
    "Close": ("关闭", "關閉"),
    "Close record": ("关闭记录", "關閉記錄"),
    "Discard Changes": ("放弃更改", "捨棄變更"),
    "Discard your changes?": ("要放弃更改吗？", "要捨棄變更嗎？"),
    "Keep Editing": ("继续编辑", "繼續編輯"),
    "The entry you are editing has changes that are not saved.": (
        "你正在编辑的记录有未保存的更改。",
        "你正在編輯的記錄有未儲存的變更。",
    ),
    # Body-load chart: the y value each substance's band sits on.
    "Lane": ("泳道", "泳道"),
    "Choose a dose on the left, or search for a substance.": (
        "在左侧选择一个剂量，或搜索物质。",
        "在左側選擇一個劑量，或搜尋物質。",
    ),
    "Move Entries": ("移动记录", "移動記錄"),
    "Move Entries…": ("移动记录…", "移動記錄…"),
    "Recent Entries (24h)": ("最近记录（24 小时）", "最近記錄（24 小時）"),
    "Record your first entry": ("添加第一条记录", "新增第一筆記錄"),
    "No entries yet": ("暂无记录", "目前沒有記錄"),
    "No recent entries": ("暂无近期记录", "目前沒有近期記錄"),
    "No entries recorded yet": ("尚未添加记录", "尚未新增記錄"),
    "Last Entry": ("最近记录", "最近記錄"),
    "1 entry": ("1 条记录", "1 筆記錄"),
    "Show %lld latest entries": ("显示最近 %lld 条记录", "顯示最近 %lld 筆記錄"),
    "Show %lld more entries": ("再显示 %lld 条记录", "再顯示 %lld 筆記錄"),
    "Record %lld Entries": ("添加 %lld 条记录", "新增 %lld 筆記錄"),
    "Adds a note to this entry": ("为这条记录添加笔记", "為這筆記錄新增筆記"),
    "Adds this entry": ("添加这条记录", "新增這筆記錄"),
    "Records this entry": ("保存这条记录", "儲存這筆記錄"),
    "Removes this entry": ("移除这条记录", "移除這筆記錄"),
    "Pick an entry to move to another session.": (
        "选择要移到其他场次的记录。",
        "選擇要移到其他場次的記錄。",
    ),
    "Move this entry to a separate session.": (
        "将这条记录移到单独的场次。",
        "將這筆記錄移到獨立的場次。",
    ),
    "Combine Repeated Entries": ("合并重复记录", "合併重複記錄"),
    "Split Days at Noon": ("以中午划分每天", "以中午劃分每天"),
    # Settings ▸ Journal ▸ Hidden Classes
    "Hidden Classes": ("隐藏类别", "隱藏類別"),
    "Hide Supplements": ("隐藏膳食补充剂", "隱藏膳食補充劑"),
    "Hide Meds & Other Classes": ("隐藏药品及其他类别", "隱藏藥品及其他類別"),
    "Shows morning and evening doses as two halves of each day. When off, a dose logged at any time counts toward the whole day.": (
        "把早间和晚间剂量显示为每天的两半。关闭后，当天任何时间记录的剂量都计入整天。",
        "把早間和晚間劑量顯示為每天的兩半。關閉後，當天任何時間記錄的劑量都計入整天。",
    ),
    "See the entries in your current session.": ("查看当前场次的记录。", "查看目前場次的記錄。"),
    "See your most recent entry and when it was recorded.": (
        "查看最近一条记录及其时间。",
        "查看最近一筆記錄及其時間。",
    ),
    "Record an entry to start your first session.": (
        "添加记录，开始第一场。",
        "新增記錄，開始第一場。",
    ),
    "Your timeline will appear here after your first entry.": (
        "添加第一条记录后，时间轴会显示在这里。",
        "新增第一筆記錄後，時間軸會顯示在這裡。",
    ),
    "Add entries to see your patterns.": ("添加记录以查看规律。", "新增記錄以查看規律。"),
    "Add entries to see modeled levels over time.": (
        "添加记录以查看模型估计的水平变化。",
        "新增記錄以查看模型估計的水平變化。",
    ),
    "Add entries to see modeled receptor load.": (
        "添加记录以查看模型估计的受体负荷。",
        "新增記錄以查看模型估計的受體負荷。",
    ),
    "Based only on the entries in your journal.": (
        "仅根据日记中的记录估计。",
        "僅根據日記中的記錄估計。",
    ),
    "Your entries sync between your iPhone and a paired Apple Watch.": (
        "你的记录会在 iPhone 和已配对的 Apple Watch 之间同步。",
        "你的記錄會在 iPhone 和已配對的 Apple Watch 之間同步。",
    ),
    "No restocks or entries yet.": ("尚无补货或使用记录。", "尚無補貨或使用記錄。"),
    "The quick time options in the “Now” menu when recording an entry.": (
        "添加记录时“现在”菜单中的快捷时间选项。",
        "新增記錄時「現在」選單中的快捷時間選項。",
    ),
    "Reported Dose Ranges": ("来源报告的剂量范围", "來源報告的劑量範圍"),
    "Entry Times": ("记录时间", "記錄時間"),
    "Session notifications use estimated timing from your entries.": (
        "场次通知使用根据记录估计的时间。",
        "場次通知使用根據記錄估計的時間。",
    ),
    "Keep substances in a fixed order. When off, recording an entry moves its substance to the front.": (
        "保持物质顺序固定。关闭后，添加记录会将对应物质移到最前。",
        "保持物質順序固定。關閉後，新增記錄會將對應物質移到最前。",
    ),
    "Reminders and adherence tracking stop. Existing entries stay in your journal.": (
        "提醒和依从性追踪将停止。已有记录仍保留在日记中。",
        "提醒和依從性追蹤將停止。已有記錄仍保留在日記中。",
    ),
    "Estimation": ("估算", "估算"),
    "Published benzodiazepine equivalence table": (
        "已发表的苯二氮䓬等效量表",
        "已發表的苯二氮平等效量表",
    ),
    "Published oral MME reference factors": (
        "已发表的口服 MME 参考系数",
        "已發表的口服 MME 參考係數",
    ),
    "Published equivalences are approximate and vary between sources. A prescriber must assess any medication change.": (
        "已发表的等效量均为近似值，不同来源之间可能存在差异。任何用药调整都须由处方医生评估。",
        "已發表的等效量均為近似值，不同來源之間可能存在差異。任何用藥調整都須由處方醫師評估。",
    ),
    "Ashton Manual, Table 1": ("《Ashton 手册》，表 1", "《Ashton 手冊》，表 1"),
    "Published oral morphine milligram equivalent (MME) factors compare amounts across opioids. They must not be used to choose a replacement dose when switching medications.": (
        "已发表的口服吗啡毫克当量（MME）系数用于比较不同阿片类药物的用量。换药时不得用这些系数确定替代剂量。",
        "已發表的口服嗎啡毫克當量（MME）係數用於比較不同鴉片類藥物的用量。換藥時不得用這些係數確定替代劑量。",
    ),
    "CDC 2022 reference factors. Individual response varies.": (
        "CDC 2022 年参考系数。个体反应存在差异。",
        "CDC 2022 年參考係數。個體反應存在差異。",
    ),
    "%@ MME per mg": ("每 mg 为 %@ MME", "每 mg 為 %@ MME"),
    "Estimates become less reliable as more entries and substances are combined.": (
        "合并的记录和物质越多，估计结果越不可靠。",
        "合併的記錄和物質越多，估計結果越不可靠。",
    ),
    "Use your check-ins to record how you actually felt. Follow prescribed directions and consult a qualified healthcare professional before making medical decisions.": (
        "通过状态确认记下你的实际感受。请遵循处方说明，并在作出医疗决定前咨询合格的医疗专业人员。",
        "透過狀態確認記下你的實際感受。請遵循處方說明，並在作出醫療決定前諮詢合格的醫療專業人員。",
    ),
    "Below model threshold": ("低于模型阈值", "低於模型閾值"),
    "Below model threshold · active metabolite may persist": (
        "低于模型阈值 · 活性代谢物可能仍存在",
        "低於模型閾值 · 活性代謝物可能仍存在",
    ),
    "%lld%% eliminated in model · threshold ~%@": (
        "模型估计已消除 %lld%% · 约 %@ 低于阈值",
        "模型估計已消除 %lld%% · 約 %@ 低於閾值",
    ),
    "Favorite a substance or record an entry on your iPhone to find it here.": (
        "在 iPhone 上收藏物质或添加记录，即可在这里找到。",
        "在 iPhone 上收藏物質或新增記錄，即可在這裡找到。",
    ),
    "^[%lld entry](inflect: true) syncing": ("正在同步 %lld 条记录", "正在同步 %lld 筆記錄"),
    # Accessibility: timeline summary, fold state, Voice Control names
    "Hides the elimination curve": ("收起消除曲线", "收起消除曲線"),
    "Nothing active now": ("目前没有生效中的物质", "目前沒有作用中的物質"),
    "peak %@ to %@": ("高峰期 %1$@ 至 %2$@", "高峰期 %1$@ 至 %2$@"),
    "effects end around %@": ("效果约在 %@ 结束", "效果約在 %@ 結束"),
    "and %lld more": ("另有 %lld 条", "另有 %lld 筆"),
    "Next dose": ("下一次", "下一次"),
    "Record": ("记录", "記錄"),
    "Dose time": ("剂量时间", "劑量時間"),
    "Options": ("选项", "選項"),
    "Info": ("说明", "說明"),
    "Check %@": ("勾选 %@", "勾選 %@"),
    "Interval presets": ("常用间隔", "常用間隔"),
    "New tag": ("新标签", "新標籤"),
    # Quick-log meal chip
    "^[%lld dose](inflect: true)": ("%lld 份剂量", "%lld 份劑量"),
    "^[%lld staged dose](inflect: true)": ("已暂存 %lld 份剂量", "已暫存 %lld 份劑量"),
    "Typical estimate": ("一般估计", "一般估計"),
    "A meal delays **%@** by %@": ("正餐会让 **%@** 起效推迟 %@", "正餐會讓 **%@** 起效延後 %@"),
    "A snack delays **%@** by %@": (
        "少量进食会让 **%@** 起效推迟 %@",
        "少量進食會讓 **%@** 起效延後 %@",
    ),
    "A typical delay for oral doses. No food study has measured **%@** itself.": (
        "口服剂量的一般推迟时间。还没有食物研究专门测量过 **%@**。",
        "口服劑量的一般延後時間。還沒有食物研究專門測量過 **%@**。",
    ),
    "%@ Custom": ("%@ 自定义", "%@ 自訂"),
    "Food doesn't delay **%@**": ("进食不会推迟 **%@** 起效", "進食不會延後 **%@** 起效"),
    "Food doesn't delay these doses": ("进食不会推迟这些剂量起效", "進食不會延後這些劑量起效"),
    "A meal delays ^[%lld dose](inflect: true) by up to ~%@": (
        "正餐会让 %lld 份剂量起效最多推迟约 %@",
        "正餐會讓 %lld 份劑量起效最多延後約 %@",
    ),
    "A snack delays ^[%lld dose](inflect: true) by up to ~%@": (
        "少量进食会让 %lld 份剂量起效最多推迟约 %@",
        "少量進食會讓 %lld 份劑量起效最多延後約 %@",
    ),
    "Empty stomach": ("空腹", "空腹"),
    "Light snack": ("少量进食", "少量進食"),
    "Full meal": ("吃过正餐", "吃過正餐"),
    "Fasted": ("空腹", "空腹"),
    "Snack": ("少量", "少量"),
    "Meal": ("正餐", "正餐"),
    "Stomach": ("进食状态", "進食狀態"),
    "Stomach: %@": ("进食状态：%@", "進食狀態：%@"),
    "Food": ("食物", "食物"),
    # Android-only strings (android/app/Sources): the document stand-in and About's Android licenses.
    "Nothing to Share": ("没有可分享的内容", "沒有可分享的內容"),
    "The file picker could not be opened.": ("无法打开文件选择器。", "無法開啟檔案選擇器。"),
    "The share sheet could not be opened.": ("无法打开分享面板。", "無法開啟分享面板。"),
    "Camera Off": ("相机已关闭", "相機已關閉"),
    "Allow Piru to use the camera in Settings to scan their code.": (
        "请在设置中允许 Piru 使用相机，以扫描对方的配对码。",
        "請在設定中允許 Piru 使用相機，以掃描對方的配對碼。",
    ),
    "This phone has no camera. Let them scan your code, then send you a session.": (
        "这部手机没有相机。让对方扫描你的配对码，再给你发送一个场次。",
        "這支手機沒有相機。讓對方掃描你的配對碼，再傳給你一個場次。",
    ),
    "The camera could not be started.": ("无法启动相机。", "無法啟動相機。"),
    "The Swift runtime, Foundation and Dispatch, which run Piru on Android.": (
        "Swift 运行时、Foundation 和 Dispatch，在 Android 上运行 Piru。",
        "Swift 執行環境、Foundation 與 Dispatch，在 Android 上執行 Piru。",
    ),
    "Kotlin, AndroidX, Jetpack Compose, Coil, ZXing, Material Symbols, swift-crypto, swift-asn1, swift-jni and swift-android-native.": (
        "Kotlin、AndroidX、Jetpack Compose、Coil、ZXing、Material Symbols、swift-crypto、swift-asn1、swift-jni 和 swift-android-native。",
        "Kotlin、AndroidX、Jetpack Compose、Coil、ZXing、Material Symbols、swift-crypto、swift-asn1、swift-jni 與 swift-android-native。",
    ),
    "ICU, the Unicode data behind dates, numbers and text on Android.": (
        "ICU，Android 上日期、数字和文本所依赖的 Unicode 数据。",
        "ICU，Android 上日期、數字與文字所依賴的 Unicode 資料。",
    ),
    "curl, part of Foundation's networking on Android.": (
        "curl，Android 上 Foundation 网络功能的一部分。",
        "curl，Android 上 Foundation 網路功能的一部分。",
    ),
    "BoringSSL, part of Foundation's networking on Android.": (
        "BoringSSL，Android 上 Foundation 网络功能的一部分。",
        "BoringSSL，Android 上 Foundation 網路功能的一部分。",
    ),
    "commonmark-java. Copyright © Robin Stocker.": (
        "commonmark-java。版权所有 © Robin Stocker。",
        "commonmark-java。版權所有 © Robin Stocker。",
    ),
    # Android-only strings: folder backup (Android/Backup/FolderBackup+Android.swift).
    "The folder picker could not be opened.": (
        "无法打开文件夹选择器。",
        "無法開啟資料夾選擇器。",
    ),
    "The backup folder could not be reached.": (
        "无法访问备份文件夹。",
        "無法存取備份資料夾。",
    ),
    "Folder": (
        "文件夹",
        "資料夾",
    ),
    "Back Up Now": (
        "立即备份",
        "立即備份",
    ),
    "Piru can no longer reach this folder. Choose it again to keep backing up.": (
        "Piru 已无法访问此文件夹。请重新选择它以继续备份。",
        "Piru 已無法存取此資料夾。請重新選擇它以繼續備份。",
    ),
    "Choose Another Folder…": (
        "选择其他文件夹…",
        "選擇其他資料夾…",
    ),
    "Turn Off Folder Backup": (
        "关闭文件夹备份",
        "關閉資料夾備份",
    ),
    "Back Up to a Folder…": (
        "备份到文件夹…",
        "備份到資料夾…",
    ),
    "Pick a folder, on this phone or in Google Drive, Dropbox or another cloud app, and Piru saves an encrypted copy of your journal there each time you leave the app. Only your passphrase opens it, and the cloud app does the uploading: Piru itself never sends it anywhere. To restore on a new phone, choose the same folder here.": (
        "选择一个文件夹，可以在本机上，也可以在 Google 云端硬盘、Dropbox 或其他云应用中，每次你离开应用时，Piru 都会在那里保存一份加密的日记副本。只有你的密码短语能打开它，上传由云应用完成：Piru 本身从不把它发送到任何地方。在新手机上恢复时，在这里选择同一个文件夹即可。",
        "選擇一個資料夾，可以在本機上，也可以在 Google 雲端硬碟、Dropbox 或其他雲端應用程式中，每次你離開應用程式時，Piru 都會在那裡儲存一份加密的日記副本。只有你的密碼短語能打開它，上傳由雲端應用程式完成：Piru 本身從不把它傳送到任何地方。在新手機上還原時，在這裡選擇同一個資料夾即可。",
    ),
    "Saved each time you leave the app, encrypted with your passphrase. Turning this off leaves the last backup in the folder.": (
        "每次你离开应用时保存，并用你的密码短语加密。关闭后，最后一份备份会留在文件夹中。",
        "每次你離開應用程式時儲存，並以你的密碼短語加密。關閉後，最後一份備份會留在資料夾中。",
    ),
    "Backup Found": (
        "找到备份",
        "找到備份",
    ),
    "This folder already holds a Piru backup. Enter its passphrase to merge it with your journal; later backups use the same passphrase.": (
        "此文件夹中已有一份 Piru 备份。输入它的密码短语即可将其与你的日记合并；之后的备份也会使用同一密码短语。",
        "此資料夾中已有一份 Piru 備份。輸入它的密碼短語即可將其與你的日記合併；之後的備份也會使用同一密碼短語。",
    ),
    "The backup was merged with your journal.": (
        "备份已与你的日记合并。",
        "備份已與你的日記合併。",
    ),
    "That passphrase didn't open the backup. Try again.": (
        "该密码短语无法打开此备份。请重试。",
        "該密碼短語無法打開此備份。請再試一次。",
    ),
    # Android-only strings: Report a Problem (Android/Views/ReportProblem+Android.swift).
    "Report a Problem": (
        "报告问题",
        "回報問題",
    ),
    "Create Report": (
        "生成报告",
        "產生報告",
    ),
    "One file with the app and Android versions, the phone model, how Piru's recent runs ended, any crash traces and Piru's own log. It holds nothing from your journal, and it leaves your phone only if you send it.": (
        "一个文件，包含应用和 Android 版本、手机型号、Piru 最近几次运行如何结束、崩溃记录以及 Piru 自身的日志。其中不含你日记里的任何内容，只有你发送时它才会离开手机。",
        "一個檔案，包含應用程式和 Android 版本、手機型號、Piru 最近幾次執行如何結束、當機記錄以及 Piru 本身的日誌。其中不含你日記裡的任何內容，只有你傳送時它才會離開手機。",
    ),
    "#bug-reports on Discord": (
        "Discord 上的 #bug-reports",
        "Discord 上的 #bug-reports",
    ),
    "Open a GitHub Issue": (
        "在 GitHub 上提交 issue",
        "在 GitHub 上提交 issue",
    ),
    "How to Report a Problem": (
        "如何报告问题",
        "如何回報問題",
    ),
    "Where to Send It": (
        "发送到哪里",
        "傳送到哪裡",
    ),
    "Attach the file and say what you were doing when it went wrong.": (
        "附上这个文件，并说明出问题时你在做什么。",
        "附上這個檔案，並說明出問題時你在做什麼。",
    ),
    "The report could not be written.": (
        "无法写入报告。",
        "無法寫入報告。",
    ),
    "Piru Closed Unexpectedly": (
        "Piru 意外关闭",
        "Piru 意外關閉",
    ),
    "A report helps fix it. It holds how Piru closed and its own log, nothing from your journal, and you choose where it goes.": (
        "一份报告有助于修复它。报告包含 Piru 如何关闭及其自身的日志，不含你日记里的任何内容，发送到哪里由你决定。",
        "一份報告有助於修復它。報告包含 Piru 如何關閉及其本身的日誌，不含你日記裡的任何內容，傳送到哪裡由你決定。",
    ),
    # Android-only strings: the substance-catalog launch gate (Android/Views/CatalogGate+Android.swift).
    "Piru Couldn't Set Up Its Substance Library": (
        "Piru 无法设置物质库",
        "Piru 無法設定物質庫",
    ),
    "Setting up the substance library needs %@ of free space on this phone. Free up some space, then try again. Your journal is untouched.": (
        "设置物质库需要这台手机有 %@ 的可用空间。腾出一些空间后再试一次。你的日记没有受到影响。",
        "設定物質庫需要這支手機有 %@ 的可用空間。騰出一些空間後再試一次。你的日記沒有受到影響。",
    ),
    "The substance library couldn't be copied onto this phone (%@). Your journal is untouched.": (
        "无法将物质库复制到这台手机上（%@）。你的日记没有受到影响。",
        "無法將物質庫複製到這支手機上（%@）。你的日記沒有受到影響。",
    ),
    "This copy of Piru is missing its substance library. Installing Piru again from its release page restores it and keeps your journal.": (
        "这个 Piru 缺少物质库。从发布页面重新安装 Piru 即可恢复，你的日记会保留。",
        "這個 Piru 缺少物質庫。從發布頁面重新安裝 Piru 即可恢復，你的日記會保留。",
    ),
    "Try Again": (
        "再试一次",
        "再試一次",
    ),
    "This schedule takes more than %@ doses to settle, so it can't be projected.": (
        "按这个方案，需要超过 %@ 剂才能达到稳态，因此无法推算。",
        "按這個方案，需要超過 %@ 劑才能達到穩態，因此無法推算。",
    ),
    # Trip report → dose.wiki's report form
    "Send to dose.wiki": ("发送到 dose.wiki", "傳送到 dose.wiki"),
    "Send to dose.wiki?": ("发送到 dose.wiki？", "傳送到 dose.wiki？"),
    "Open": ("打开", "開啟"),
    "This opens dose.wiki's trip report form with this session filled in. Nothing is sent until you submit it there.": (
        "这会在 dose.wiki 打开体验报告表单，并填好这个场次的内容。你在那里提交之前，什么都不会发送。",
        "這會在 dose.wiki 開啟體驗報告表單，並填好這個場次的內容。你在那裡送出之前，什麼都不會傳送。",
    ),
    "Some long notes were shortened or left out to fit.": (
        "部分较长的记录已被缩短或省略，以便放得下。",
        "部分較長的紀錄已被縮短或省略，以便放得下。",
    ),
    # Settings: the community links (Views/Settings/CommunitySection.swift); Android's update check
    # (android/app/Sources/Piru/Android/Views/AppUpdate+Android.swift).
    "Discord": (
        "Discord",
        "Discord",
    ),
    "Piru %@ is available": (
        "Piru %@ 已推出",
        "Piru %@ 已推出",
    ),
    "It is on GitHub, where Piru comes from, and installing it over this version keeps your journal.": (
        "新版本在 GitHub 上，也就是 Piru 的来源；直接安装在当前版本之上会保留你的日记。",
        "新版本在 GitHub 上，也就是 Piru 的來源；直接安裝在目前版本之上會保留你的日記。",
    ),
    "Download": (
        "下载",
        "下載",
    ),
    "Check for Updates": (
        "检查更新",
        "檢查更新",
    ),
    "Once a day, Piru asks GitHub for the newest release. Nothing about you or your journal is sent.": (
        "Piru 每天向 GitHub 查询一次最新版本。不会发送任何关于你或你日记的信息。",
        "Piru 每天向 GitHub 查詢一次最新版本。不會傳送任何關於你或你日記的資訊。",
    ),
    # Shortcuts actions (Piru/Intents): titles, parameter help, the summary line, the result dialog.
    "Log Dose": ("记录剂量", "記錄劑量"),
    "Start Dose Log": ("开始记录剂量", "開始記錄劑量"),
    "Saves a dose to the journal without opening Piru.": (
        "不打开 Piru，直接把一份剂量保存到日记。",
        "不開啟 Piru，直接把一份劑量儲存到日記。",
    ),
    "What was eaten before an oral dose.": ("口服剂量之前吃了什么。", "口服劑量之前吃了什麼。"),
    "Log ${amount} ${unit} of ${substance}": (
        "记录 ${amount} ${unit} ${substance}",
        "記錄 ${amount} ${unit} ${substance}",
    ),
    "Start a dose log for ${substance}": (
        "为 ${substance} 开始记录剂量",
        "為 ${substance} 開始記錄劑量",
    ),
    "Logged %@.": ("已记录 %@。", "已記錄 %@。"),
    "The journal could not be opened.": ("无法打开日记。", "無法開啟日記。"),
    "Custom substance": ("自定义物质", "自訂物質"),
    # Spreadsheet (CSV/TSV) import and export. zh-Hans row 行 / column 列; zh-Hant row 列 / column 欄.
    "Not Imported": ("不导入", "不匯入"),
    "Latitude": ("纬度", "緯度"),
    "Longitude": ("经度", "經度"),
    "Approximate": ("大约", "大約"),
    "Day/Month/Year": ("日/月/年", "日/月/年"),
    "Month/Day/Year": ("月/日/年", "月/日/年"),
    "Recognized": ("已识别", "已辨識"),
    "Likely": ("可能", "可能"),
    "Guessed": ("推测", "推測"),
    "Not in Piru's library, kept as written: %@.": (
        "不在 Piru 物质库中，按原文保留：%@。",
        "不在 Piru 物質庫中，按原文保留：%@。",
    ),
    "Doses Piru couldn't read are imported as unknown doses, with the text kept in their notes: rows %@.": (
        "Piru 无法读取的剂量以未知剂量导入，原文保留在备注中：第 %@ 行。",
        "Piru 無法讀取的劑量以未知劑量匯入，原文保留在備註中：第 %@ 列。",
    ),
    "Rows with no time of day are placed at noon: rows %@.": (
        "没有时间的行记为中午：第 %@ 行。",
        "沒有時間的列記為中午：第 %@ 列。",
    ),
    "Row %lld: no substance": ("第 %lld 行：没有物质", "第 %lld 列：沒有物質"),
    "Row %lld: no date": ("第 %lld 行：没有日期", "第 %lld 列：沒有日期"),
    "Row %lld: “%@” isn't a date Piru can read": (
        "第 %lld 行：Piru 无法读取日期“%@”",
        "第 %lld 列：Piru 無法讀取日期「%@」",
    ),
    "The latitude column has values past 90°, which only a longitude can have.": (
        "纬度列中有超过 90° 的数值，只有经度才可能这样。",
        "緯度欄中有超過 90° 的數值，只有經度才可能這樣。",
    ),
    "%@ and %lld more": ("%@，另有 %lld 个", "%@，另有 %lld 個"),
    "Dose as written: %@": ("剂量原文：%@", "劑量原文：%@"),
    "Route as written: %@": ("给药途径原文：%@", "給藥途徑原文：%@"),
    "Column %@": ("第 %@ 列", "第 %@ 欄"),
    "This file is too large to import. Split it into smaller files and import each one.": (
        "文件太大，无法导入。请拆分成较小的文件后逐个导入。",
        "檔案太大，無法匯入。請拆分成較小的檔案後逐一匯入。",
    ),
    "This file isn't text Piru can read. Export the sheet as CSV and try again.": (
        "这个文件不是 Piru 能读取的文本。请将表格导出为 CSV 后重试。",
        "這個檔案不是 Piru 能讀取的文字。請將試算表匯出為 CSV 後重試。",
    ),
    "This file has no columns Piru can read. Export the sheet as CSV, with one dose per row.": (
        "这个文件中没有 Piru 能读取的列。请将表格导出为 CSV，每行一个剂量。",
        "這個檔案中沒有 Piru 能讀取的欄。請將試算表匯出為 CSV，每列一個劑量。",
    ),
    "Import a Spreadsheet": ("导入电子表格", "匯入試算表"),
    "Columns": ("列", "欄位"),
    "Preview": ("预览", "預覽"),
    "Imported": ("已导入", "已匯入"),
    "Back": ("返回", "返回"),
    "Import": ("导入", "匯入"),
    "Choose File…": ("选择文件…", "選擇檔案…"),
    "A sheet with several tabs exports one file per tab. Import each one; doses already in your journal are skipped.": (
        "含多个工作表的表格会按工作表分别导出为文件。逐个导入即可；日记中已有的剂量会被跳过。",
        "含多個工作表的試算表會按工作表分別匯出為檔案。逐一匯入即可；日記中已有的劑量會被略過。",
    ),
    "Doses imported": ("已导入的剂量", "已匯入的劑量"),
    "Already in your journal": ("日记中已有", "日記中已有"),
    "Imported doses are grouped into sessions in your journal.": (
        "导入的剂量会在日记中按场次分组。",
        "匯入的劑量會在日記中按場次分組。",
    ),
    "Import Another File": ("导入另一个文件", "匯入另一個檔案"),
    "Piru guessed what each column holds. Change any that are wrong.": (
        "Piru 推测了每一列的内容。如有错误，请修改。",
        "Piru 推測了每一欄的內容。如有錯誤，請修改。",
    ),
    "Choose a Date column and a Substance column to continue.": (
        "请选择一个“日期”列和一个“物质”列以继续。",
        "請選擇一個「日期」欄和一個「物質」欄以繼續。",
    ),
    "Field": ("字段", "欄位"),
    "Date Order": ("日期顺序", "日期順序"),
    "Swap Latitude and Longitude": ("交换纬度和经度", "交換緯度和經度"),
    "Decimal Mark": ("小数点符号", "小數點符號"),
    "Comma (1,5)": ("逗号（1,5）", "逗號（1,5）"),
    "Point (1.5)": ("句点（1.5）", "句點（1.5）"),
    "“%@” could be a decimal or a number in thousands. Choose the decimal mark this file uses.": (
        "“%@”既可能是小数，也可能是带千位分隔符的数。请选择这个文件使用的小数点符号。",
        "「%@」既可能是小數，也可能是帶千位分隔符號的數。請選擇這個檔案使用的小數點符號。",
    ),
    "Doses to import": ("待导入的剂量", "待匯入的劑量"),
    "Rows read": ("已读取的行", "已讀取的列"),
    "Nothing is saved until you tap Import.": (
        "轻点“导入”之前不会保存任何内容。",
        "點一下「匯入」之前不會儲存任何內容。",
    ),
    "First Doses": ("前几条剂量", "前幾筆劑量"),
    "And %lld more.": ("另有 %lld 条。", "另有 %lld 筆。"),
    "Map location": ("地图位置", "地圖位置"),
    "Spreadsheet (CSV)": ("电子表格（CSV）", "試算表（CSV）"),
    "One row per dose, for Excel, Numbers or Google Sheets. Imports back into Piru": (
        "每个剂量一行，可用于 Excel、Numbers 或 Google 表格，也能再导入 Piru",
        "每個劑量一列，可用於 Excel、Numbers 或 Google 試算表，也能再匯入 Piru",
    ),
    # Mac window toolbar and the empty detail column of a split tab
    "Shortcuts": ("快捷操作", "快速操作"),
    "Nothing Open": ("未打开内容", "未開啟內容"),
    "Choose something from the list to see it here.": (
        "从列表中选择一项，在这里查看。",
        "從清單中選擇一項，在這裡查看。",
    ),
    # Settings ▸ Language
    "Language": ("语言", "語言"),
    "System": ("跟随系统", "跟隨系統"),
    "Me": ("我", "我"),
    "This device's own profile can't be deleted.": (
        "无法删除本设备自己的个人资料。",
        "無法刪除本裝置自己的個人檔案。",
    ),
    "That profile no longer exists.": ("该个人资料已不存在。", "該個人檔案已不存在。"),
    "A profile needs a name.": ("个人资料需要一个名字。", "個人檔案需要一個名字。"),
    "Profiles": ("个人资料", "個人檔案"),
    "Manage Profiles…": ("管理个人资料…", "管理個人檔案…"),
    "Profile: %@": ("个人资料：%@", "個人檔案：%@"),
    "Profile": ("个人资料", "個人檔案"),
    "%@'s journal": ("%@的日记", "%@的日記"),
    "Add Profile": ("添加个人资料", "新增個人檔案"),
    "This device · Apple Health": ("本设备 · Apple 健康", "本裝置 · Apple 健康"),
    "New Profile": ("新建个人资料", "新增個人檔案"),
    "Couldn't Save Profile": ("无法保存个人资料", "無法儲存個人檔案"),
    "Avatar": ("头像", "頭像"),
    "Letters": ("字母", "字母"),
    "Emoji": ("表情符号", "表情符號"),
    "From the name": ("取自名字", "取自名字"),
    "One emoji": ("一个表情符号", "一個表情符號"),
    "Delete Profile": ("删除个人资料", "刪除個人檔案"),
    "Delete %@?": ("删除%@？", "刪除%@？"),
    "Delete %@ and Their Journal": ("删除%@及其日记", "刪除%@及其日記"),
    "Couldn't Delete Profile": ("无法删除个人资料", "無法刪除個人檔案"),
    "Rose": ("玫瑰", "玫瑰"),
    "Plum": ("梅紫", "梅紫"),
    "Violet": ("紫罗兰", "紫羅蘭"),
    "Indigo": ("靛蓝", "靛藍"),
    "Ocean": ("海蓝", "海藍"),
    "Teal": ("青绿", "青綠"),
    "Forest": ("森林绿", "森林綠"),
    "Amber": ("琥珀", "琥珀"),
    # Profiles: logging for someone else
    "For": ("为", "為"),
    "Goes into %@'s journal": ("记入%@的日记", "記入%@的日記"),
    "Log For": ("记录给", "記錄給"),
    "Log for: %@": ("记录给：%@", "記錄給：%@"),
    "Log for": ("记录给", "記錄給"),
    "Put each person's doses in": ("将每个人的剂量放入", "將每個人的劑量放入"),
    "This file has doses for one person": ("此文件包含一个人的剂量", "此檔案包含一個人的劑量"),
    "This file has doses for %lld people": (
        "此文件包含 %lld 个人的剂量",
        "此檔案包含 %lld 個人的劑量",
    ),
    "^[%lld experience](inflect: true)": ("%lld 次体验", "%lld 次體驗"),
    "Unnamed": ("未命名", "未命名"),
    "You": ("你", "你"),
    "Put %@'s doses in": ("将%@的剂量放入", "將%@的劑量放入"),
    "This Profile": ("此个人资料", "此個人檔案"),
    "Everyone": ("所有人", "所有人"),
    "Restore Profiles": (
        "恢复个人资料",
        "還原個人檔案",
    ),
    "Here: %@": (
        "此设备上：%@",
        "此裝置上：%@",
    ),
    "From another device": ("来自另一台设备", "來自另一部裝置"),
    "Keep This Device's": (
        "保留此设备的",
        "保留此裝置的",
    ),
    "Use the Backup's": (
        "使用备份中的",
        "使用備份中的",
    ),
    "Into Your Journal": (
        "并入你的日记",
        "併入你的日記",
    ),
    "Into Your Journal as %@": (
        "并入你的日记，改名为%@",
        "併入你的日記，改名為%@",
    ),
    "As a New Profile": (
        "作为新的个人资料",
        "作為新的個人檔案",
    ),
    # Profiles: shared sessions
    "With %@": ("与%@一起", "與%@一起"),
    "%lld others": ("另外 %lld 人", "另外 %lld 人"),
    "Shared with %@": ("与%@共享", "與%@共享"),
    "Shows %@'s session": ("显示%@的场次", "顯示%@的場次"),
    "%@'s Session": ("%@的场次", "%@的場次"),
    "Open %@'s Journal": ("打开%@的日记", "開啟%@的日記"),
    "Unlink %@'s Session": ("取消关联%@的场次", "取消連結%@的場次"),
    "Every dose stays in both journals. This session stops showing %@ beside yours.": (
        "每一剂仍保留在双方的日记中。此场次不再把%@和你的并列显示。",
        "每一劑仍保留在雙方的日記中。此場次不再把%@和你的並列顯示。",
    ),
    "Couldn't Remove": ("无法移除", "無法移除"),
    "Add People…": ("添加成员…", "加入成員…"),
    "Add People": ("添加成员", "加入成員"),
    "Links the session each person logged around the same time.": (
        "关联每个人在同一时间前后记录的场次。",
        "連結每個人在同一時間前後記錄的場次。",
    ),
    "%@ has no session around this time.": (
        "%@在这段时间前后没有场次。",
        "%@在這段時間前後沒有場次。",
    ),
    "In this session": ("已在此场次中", "已在此場次中"),
    "Couldn't Add": ("无法添加", "無法加入"),
    # Profiles across devices
    "This session has no doses to share.": ("此场次没有可分享的剂量。", "此場次沒有可分享的劑量。"),
    "Choose someone to share with.": ("选择要分享的对象。", "選擇要分享的對象。"),
    "This share was sent to someone else.": ("这份分享是发给别人的。", "這份分享是傳給別人的。"),
    "This share is damaged or was changed after it was sent.": (
        "这份分享已损坏，或在发送后被改动过。",
        "這份分享已損壞，或在傳送後被改動過。",
    ),
    "This share came from one of your own journals.": (
        "这份分享来自你自己的某个日记。",
        "這份分享來自你自己的某個日記。",
    ),
    "Scan from Photo": ("从照片扫描", "從照片掃描"),
    "Check Code": ("校验码", "檢查碼"),
    "Pair": ("配对", "配對"),
    "Scanner Unavailable": ("扫描器不可用", "掃描器無法使用"),
    "Share With": ("分享给", "分享給"),
    "Share With…": ("分享给…", "分享給…"),
    "Piru Session": ("Piru 场次", "Piru 場次"),
    "Send": ("发送", "傳送"),
    "Paired %@": ("%@配对", "%@配對"),
    "People": ("其他人", "其他人"),
    "Unpair %@?": ("取消与%@的配对？", "取消與%@的配對？"),
    "Couldn't Open": ("无法打开", "無法開啟"),
    "Nothing Here": ("这里什么都没有", "這裡什麼都沒有"),
    "Pair with %@?": ("与%@配对？", "與%@配對？"),
    "Paired": ("已配对", "已配對"),
    "%@ shared a session": ("%@分享了一个场次", "%@分享了一個場次"),
    "Add to Your Journal": ("添加到你的日记", "加入你的日記"),
    "Shows beside your session from the same time. Their doses stay out of your own curves and stats.": (
        "会显示在你同一时间的场次旁边。对方的剂量不会进入你自己的曲线和统计。",
        "會顯示在你同一時間的場次旁邊。對方的劑量不會進入你自己的曲線和統計。",
    ),
    "Shared Session": ("共享场次", "共享場次"),
    "Added %@'s session": ("已添加%@的场次", "已加入%@的場次"),
    "It shows beside your session from the same time.": (
        "它会显示在你同一时间的场次旁边。",
        "它會顯示在你同一時間的場次旁邊。",
    ),
    "Open Session": ("打开场次", "開啟場次"),
    "Your name": ("你的名字", "你的名字"),
    "Save Name": ("保存名字", "儲存名字"),
    "Your Name": ("你的名字", "你的名字"),
    "This is from a different phone. Add it only if you know who sent it.": (
        "这来自另一部手机。只有在你知道是谁发送的情况下才添加。",
        "這來自另一支手機。只有在你知道是誰傳送的情況下才加入。",
    ),
    "The check code shows here once %@ sends you a session.": (
        "%@给你发送场次后，校验码会显示在这里。",
        "%@傳送場次給你後，檢查碼會顯示在這裡。",
    ),
    # Profiles: shared stock and your name
    "Shared": ("共享", "共享"),
    "%@'s": ("%@的", "%@的"),
    "Shared with you": ("与你共享", "與你共享"),
    "Shared by %@": ("由%@共享", "由%@共享"),
    "Other profiles show you by this name.": (
        "其他个人资料会用这个名字显示你。",
        "其他個人檔案會用這個名字顯示你。",
    ),
    "View Options": ("显示选项", "顯示選項"),
    "Photo": ("照片", "照片"),
    "Choose Photo": ("选择照片", "選擇照片"),
    "Choose Another Photo": ("选择其他照片", "選擇其他照片"),
    "Couldn't Use This Photo": ("无法使用这张照片", "無法使用這張照片"),
    "Move and Scale": ("移动和缩放", "移動和縮放"),
    "Choose": ("选取", "選取"),
    "Drag to move it, pinch to scale it.": (
        "拖动以移动，双指捏合以缩放。",
        "拖移以移動，雙指捏合以縮放。",
    ),
    # Insights and Usage: the window a count covers
    "Last %lld days": ("最近 %lld 天", "最近 %lld 天"),
    # Med form: what the schedule picker picks
    "Repeats": ("重复", "重複"),
    # Pharmacology hero: NMDA enantiomer potency bars
    "S-enantiomer": ("S-对映体", "S-對映體"),
    "R-enantiomer": ("R-对映体", "R-對映體"),
    "racemate": ("外消旋体", "外消旋體"),
    # Charts, tolerance and Android About, 2026-11-24.
    "Every entry is in a class hidden in Settings ▸ Journal.": (
        "所有记录都属于在“设置 ▸ 日记”中隐藏的类别。",
        "所有記錄都屬於在「設定 ▸ 日記」中隱藏的類別。",
    ),
    "%@ · active until %@": ("%@ · 活性持续至 %@", "%@ · 活性持續至 %@"),
    "%@ %@ now": ("%@ 现在 %@", "%@ 現在 %@"),
    "%@ runs past the chart, to ~%@.": ("%@ 超出图表范围，约至 %@。", "%@ 超出圖表範圍，約至 %@。"),
    "%lld%% eliminated in model": ("模型中已清除 %lld%%", "模型中已清除 %lld%%"),
    "%lld%% of %@ %@ left": ("剩余 %1$lld%%（共 %2$@ %3$@）", "剩餘 %1$lld%%（共 %2$@ %3$@）"),
    "by %@": ("最迟 %@", "最遲 %@"),
    "Ceiling": ("上限", "上限"),
    "Daily dose, in multiples of the lowest one measured: %@ mg gabapentin, %@ mg pregabalin.": (
        "每日剂量，以测得最低剂量的倍数表示：加巴喷丁 %@ mg，普瑞巴林 %@ mg。",
        "每日劑量，以測得最低劑量的倍數表示：加巴噴丁 %@ mg，普瑞巴林 %@ mg。",
    ),
    "Each curve is a percentage of its own peak.": (
        "每条曲线以其自身峰值的百分比表示。",
        "每條曲線以其自身峰值的百分比表示。",
    ),
    "Floor": ("下限", "下限"),
    "Near baseline": ("接近基线", "接近基線"),
    "Near baseline around %@": ("约在 %@ 接近基线", "約在 %@ 接近基線"),
    "Near baseline now": ("现在已接近基线", "現在已接近基線"),
    "Near baseline now with no further doses": (
        "不再服用的话，现在已接近基线",
        "不再服用的話，現在已接近基線",
    ),
    "No entries match the substance filter in this range.": (
        "此范围内没有符合物质筛选条件的记录。",
        "此範圍內沒有符合物質篩選條件的記錄。",
    ),
    "Nothing above baseline": ("没有高于基线的项目", "沒有高於基線的項目"),
    "Now %@ %@": ("现在 %@ %@", "現在 %@ %@"),
    "Overlap end": ("重叠结束", "重疊結束"),
    "Overlap start": ("重叠开始", "重疊開始"),
    "Plateaus around %@, %@× one dose, reached %@; now %@": (
        "在 %1$@ 左右达到平台期，为单次剂量的 %2$@ 倍，%3$@ 达到；现在 %4$@",
        "在 %1$@ 左右達到平台期，為單次劑量的 %2$@ 倍，%3$@ 達到；現在 %4$@",
    ),
    "Reached": ("已达到", "已達到"),
    "Share of the dose absorbed": ("剂量被吸收的比例", "劑量被吸收的比例"),
    "Showing %lld of %lld": ("显示 %2$lld 项中的 %1$lld 项", "顯示 %2$lld 項中的 %1$lld 項"),
    "The modeled level from now, fading over the time shown.": (
        "从现在起的模型水平，在所示时间内逐渐减弱。",
        "從現在起的模型水平，在所示時間內逐漸減弱。",
    ),
    "Tomorrow": ("明天", "明天"),
    "Under %@ in the model now: %@.": ("模型中现在低于 %@：%@。", "模型中現在低於 %@：%@。"),
    "With no further doses, near baseline around %@": (
        "不再服用的话，约在 %@ 接近基线",
        "不再服用的話，約在 %@ 接近基線",
    ),
    "SkipUI and SkipFuseUI, the parts of Skip that draw Piru's screens on Android. Piru's changes to them are in android/vendor in its repository.": (
        "SkipUI 和 SkipFuseUI，Skip 中在 Android 上绘制 Piru 界面的部分。Piru 对它们的修改位于其代码库的 android/vendor 中。",
        "SkipUI 與 SkipFuseUI，Skip 中在 Android 上繪製 Piru 畫面的部分。Piru 對它們的修改位於其程式庫的 android/vendor 中。",
    ),
    "Skip's other modules, which run Piru's Swift code on Android. Piru's changes to them are in android/vendor in its repository.": (
        "Skip 的其他模块，在 Android 上运行 Piru 的 Swift 代码。Piru 对它们的修改位于其代码库的 android/vendor 中。",
        "Skip 的其他模組，在 Android 上執行 Piru 的 Swift 程式碼。Piru 對它們的修改位於其程式庫的 android/vendor 中。",
    ),
    # Skins picker and Tools card.
    "Current skin": ("当前皮肤", "目前的皮膚"),
    "All Skins": ("所有皮肤", "所有皮膚"),
    "Layout": ("布局", "版面"),
    "Grid": ("网格", "網格"),
    "Large": ("大图", "大圖"),
    "List": ("列表", "清單"),
    "Skin": ("皮肤", "皮膚"),
    "Shows today's meds": ("显示今天的药物", "顯示今天的藥物"),
    "Entries recorded per day": ("每天添加的记录", "每天新增的記錄"),
    "substances": ("物质", "物質"),
    "per day": ("每日", "每日"),
    "Activity · %lld weeks": ("活动 · %lld 周", "活動 · %lld 週"),
    "%lld%% left": ("剩余 %lld%%", "剩餘 %lld%%"),
    "before %@": ("%@ 之前", "%@ 之前"),
    "after %@": ("%@ 之后", "%@ 之後"),
    "Help and suggestions": ("帮助与建议", "協助與建議"),
    "Range: %@ %@": ("范围：%@ %@", "範圍：%@ %@"),
    "Range: %@ – %@ %@": ("范围：%@–%@ %@", "範圍：%@–%@ %@"),
    "^[%lld favorite](inflect: true)": ("%lld 个收藏", "%lld 個收藏"),
    "^[%lld color](inflect: true)": ("%lld 种颜色", "%lld 種顏色"),
    "^[%lld custom substance](inflect: true)": ("%lld 种自定义物质", "%lld 種自訂物質"),
    "^[%lld custom unit](inflect: true)": ("%lld 个自定义单位", "%lld 個自訂單位"),
    "Record an Entry": ("添加记录", "新增記錄"),
    "Frequently Used": ("常用", "常用"),
    "Browse by Class": ("按类别浏览", "按類別瀏覽"),
    "Last %lld Days": ("最近 %lld 天", "最近 %lld 天"),
    "All Time": ("全部时间", "全部時間"),
    "Most reported at this dose": ("此剂量下最常报告", "此劑量下最常報告"),
    "As Needed": ("按需", "按需"),
    "New Time on %@": ("%@ 的新时间", "%@ 的新時間"),
    "After Your Latest Dose": ("在你最近一次剂量之后", "在你最近一次劑量之後"),
    "Branded Formulations": ("品牌制剂", "品牌製劑"),
    "By Mechanism": ("按机制", "按機制"),
    "Cross-Tolerance": ("交叉耐受", "交叉耐受"),
    "Display Name": ("显示名称", "顯示名稱"),
    "Effect-Selective Tolerance": ("效应选择性耐受", "效應選擇性耐受"),
    "Heart Data": ("心脏数据", "心臟資料"),
    "Model Boundary": ("模型边界", "模型邊界"),
    "PK Columns": ("药代动力学列", "藥物動力學欄"),
    "Shared With": ("共享对象", "共享對象"),
    "Shulgin Scale": ("舒尔金量表", "舒爾金量表"),
    "The Learned Part of Tolerance": ("耐受中学习来的部分", "耐受中學習來的部分"),
    "Three Timescales": ("三种时间尺度", "三種時間尺度"),
    "Why This Source": ("为何选此来源", "為何選此來源"),
    "Your Weight": ("你的体重", "你的體重"),
    "11-OH-THC (Edibles)": ("11-OH-THC（食用大麻）", "11-OH-THC（食用大麻）"),
    "All Categories": ("全部类别", "全部類別"),
    "From Your Last 48 Hours": ("来自你最近 48 小时", "來自你最近 48 小時"),
    "Handling & Storage": ("处理与储存", "處理與儲存"),
    "Next in Rotation": ("下一个轮换部位", "下一個輪換部位"),
    "Reconstitution Calculator": ("复溶计算器", "復溶計算器"),
    "Reference Table": ("参考表", "參考表"),
    "Heart rate on this graph": ("在此图表上显示心率", "在此圖表上顯示心率"),
    "Turn On": ("打开", "開啟"),
    "This device": ("本设备", "本裝置"),
    "Full supply": ("满量", "滿量"),
    "One dose": ("单次剂量", "單次劑量"),
    "Known risks for any combination": ("任意组合的已知风险", "任意組合的已知風險"),
    "Backed up to iCloud %@": ("%@ 已备份到 iCloud", "%@ 已備份到 iCloud"),
    "Storage, exports, and recovery snapshots": (
        "存储、导出与恢复快照",
        "儲存空間、匯出與復原快照",
    ),
    "Log an injectable estradiol or testosterone ester to see estimated levels.": (
        "记录一次注射用雌二醇或睾酮酯，即可查看估算水平。",
        "記錄一次注射用雌二醇或睪固酮酯，即可查看估算濃度。",
    ),
    "Log an Injection": ("记录注射", "記錄注射"),
    # App Lock and Privacy
    "App Lock": ("应用锁", "App 鎖定"),
    "Lock Piru": ("锁定 Piru", "鎖定 Piru"),
    "Face ID": ("面容 ID", "Face ID"),
    "Touch ID": ("触控 ID", "Touch ID"),
    "Optic ID": ("视控 ID", "Optic ID"),
    "Fingerprint or Face": ("指纹或面部", "指紋或臉部"),
    "Change Passcode": ("更改密码", "更改密碼"),
    "Lock After": ("锁定时间", "鎖定時間"),
    "Immediately": ("立即", "立即"),
    "1 Minute": ("1 分钟", "1 分鐘"),
    "15 Minutes": ("15 分钟", "15 分鐘"),
    "Lock Now": ("立即锁定", "立即鎖定"),
    "Outside Piru": ("Piru 之外", "Piru 之外"),
    "Hide Details": ("隐藏详情", "隱藏詳細資訊"),
    "Blur in App Switcher": ("在 App 切换器中模糊", "在 App 切換器中模糊"),
    "Enter Piru Passcode": ("输入 Piru 密码", "輸入 Piru 密碼"),
    "Use Face ID": ("使用面容 ID", "使用 Face ID"),
    "Use Touch ID": ("使用触控 ID", "使用 Touch ID"),
    "Use Optic ID": ("使用视控 ID", "使用 Optic ID"),
    "Use Fingerprint or Face": ("使用指纹或面部", "使用指紋或臉部"),
    "Try again at %@": ("请在 %@ 重试", "請在 %@ 重試"),
    "Passcode": ("密码", "密碼"),
    "%lld of %lld digits entered": ("已输入 %1$lld / %2$lld 位", "已輸入 %1$lld / %2$lld 位"),
    "Open Piru": ("打开 Piru", "開啟 Piru"),
    "Enter Your Passcode": ("输入你的密码", "輸入你的密碼"),
    "Create a Decoy Passcode": ("创建伪装密码", "建立偽裝密碼"),
    "Enter a New Passcode": ("输入新密码", "輸入新密碼"),
    "Create a Piru Passcode": ("创建 Piru 密码", "建立 Piru 密碼"),
    "Enter It Again": ("再次输入", "再次輸入"),
    "Those didn't match. Start again.": (
        "两次输入不一致，请重新开始。",
        "兩次輸入不一致，請重新開始。",
    ),
    "Couldn't save the passcode. Try again.": ("无法保存密码，请重试。", "無法儲存密碼，請重試。"),
    "Reminder": ("提醒", "提醒"),
    # Device backups
    "Files": ("文件", "檔案"),
    "Protect with a Passphrase Instead": ("改用口令保护", "改用通行碼保護"),
    "Use iCloud Keychain Instead": ("改用 iCloud 钥匙串", "改用 iCloud 鑰匙圈"),
    "Couldn't Change the Backup Key": ("无法更改备份密钥", "無法更改備份金鑰"),
    "Waiting for iCloud Keychain": ("正在等待 iCloud 钥匙串", "正在等待 iCloud 鑰匙圈"),
    "Restore Your Journal": ("恢复你的日记", "還原你的日記"),
    "Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.": (
        "你的日记在这台设备上 Piru 的加密备份里。用你的口令即可打开。",
        "你的日記在這部裝置上 Piru 的加密備份裡。用你的通行碼即可開啟。",
    ),
    # Decoy Journal
    "Decoy Journal": ("伪装日记", "偽裝日記"),
    "Needs App Lock": ("需要应用锁", "需要 App 鎖定"),
    "A second journal of coffee and vitamins that opens in place of yours.": (
        "第二本日记，记的是咖啡和维生素，会代替你的日记打开。",
        "第二本日記，記的是咖啡和維他命，會代替你的日記開啟。",
    ),
    "Everyday": ("日常", "日常"),
    "Coffee and vitamins, most days": (
        "咖啡和维生素，大多数日子都有",
        "咖啡和維他命，大多數日子都有",
    ),
    "Shows": ("显示内容", "顯示內容"),
    "Decoy Passcode": ("伪装密码", "偽裝密碼"),
    "At the lock screen": ("在锁定界面输入", "在鎖定畫面輸入"),
    "Back Tap": ("轻点背面", "背面輕點"),
    "Set up in Shortcuts": ("在“快捷指令”中设置", "在「捷徑」中設定"),
    "Every Launch": ("每次启动", "每次啟動"),
    "Until you enter your passcode": ("直到你输入密码", "直到你輸入密碼"),
    "Open It With": ("打开方式", "開啟方式"),
    "For Back Tap, make a shortcut with Piru's Switch Journal action, then pick it in Settings ▸ Accessibility ▸ Touch ▸ Back Tap.": (
        "要使用“轻点背面”，请用 Piru 的“切换日记”操作创建一个快捷指令，然后在“设置 ▸ 辅助功能 ▸ 触控 ▸ 轻点背面”中选择它。",
        "要使用「背面輕點」，請用 Piru 的「切換日記」動作建立一個捷徑，然後在「設定 ▸ 輔助使用 ▸ 觸控 ▸ 背面輕點」中選擇它。",
    ),
    "Turn Off Decoy Journal?": ("关闭伪装日记？", "關閉偽裝日記？"),
    "Delete Decoy Journal": ("删除伪装日记", "刪除偽裝日記"),
    "Turning it off deletes the decoy journal and everything logged in it.": (
        "关闭后会删除伪装日记以及其中记录的全部内容。",
        "關閉後會刪除偽裝日記以及其中記錄的全部內容。",
    ),
    "Couldn't Change Decoy Journal": ("无法更改伪装日记", "無法更改偽裝日記"),
    "Switch Journal": ("切换日记", "切換日記"),
    "Switches the journal Piru shows.": ("切换 Piru 显示的日记。", "切換 Piru 顯示的日記。"),
    # Seal When iPhone Locks
    # Device backups: opt-in, the backup key by hand
    "Backup Key": ("备份密钥", "備份金鑰"),
    "Show Backup Key": ("显示备份密钥", "顯示備份金鑰"),
    "Enter a Backup Key": ("输入备份密钥", "輸入備份金鑰"),
    "Enter the Backup Key": ("输入这份备份的密钥", "輸入這份備份的金鑰"),
    "Use Key": ("使用密钥", "使用金鑰"),
    "Keep it where you keep passwords. Anyone who has it can open your Piru backups.": (
        "请把它和你的密码存放在一起。任何拿到它的人都能打开你的 Piru 备份。",
        "請把它和你的密碼存放在一起。任何拿到它的人都能開啟你的 Piru 備份。",
    ),
    "That isn't a Piru backup key. A key is 64 characters: digits and the letters A to F.": (
        "这不是 Piru 备份密钥。密钥由 64 个字符组成：数字和字母 A 到 F。",
        "這不是 Piru 備份金鑰。金鑰由 64 個字元組成：數字和字母 A 到 F。",
    ),
    "That key doesn't open this backup.": (
        "这把密钥打不开这份备份。",
        "這把金鑰打不開這份備份。",
    ),
    # Device backups: the key section's notes
    "Your passphrase opens Piru's encrypted backups. Without it, they can't be opened.": (
        "你的口令可以打开 Piru 的加密备份。没有口令，备份无法打开。",
        "你的通行碼可以開啟 Piru 的加密備份。沒有通行碼，備份無法開啟。",
    ),
    "Restock Inventory": ("补充库存", "補充庫存"),
    "Adds stock to tracked items without opening Piru, and returns each item's new amount on hand.": (
        "不打开 Piru 即为追踪的项目补充库存，并返回每项新的现有量。",
        "不開啟 Piru 即為追蹤的項目補充庫存，並傳回每項新的現有量。",
    ),
    "Items": ("项目", "項目"),
    "Added to each item, in the item's own unit. Leave empty to repeat each item's last refill.": (
        "以各项目自己的单位加到每一项。留空则重复每项上次的补充量。",
        "以各項目自己的單位加到每一項。留空則重複每項上次的補充量。",
    ),
    "Mark as Full Supply": ("标记为满量", "標記為滿量"),
    "Restock ${items} by ${amount}": ("为${items}补充${amount}", "為${items}補充${amount}"),
    "Restock All Inventory": ("补充全部库存", "補充全部庫存"),
    "Repeats each tracked item's last refill without opening Piru, and returns each item's new amount on hand.": (
        "不打开 Piru 即为每个追踪的项目重复上次的补充量，并返回每项新的现有量。",
        "不開啟 Piru 即為每個追蹤的項目重複上次的補充量，並傳回每項新的現有量。",
    ),
    "Restock every tracked item": ("补充每个追踪的项目", "補充每個追蹤的項目"),
    "Restock All": ("全部补充", "全部補充"),
    "%@: %@ on hand": ("%1$@：现有 %2$@", "%1$@：現有 %2$@"),
    "%@: %@ on hand, still low": ("%1$@：现有 %2$@，库存仍不足", "%1$@：現有 %2$@，庫存仍不足"),
    "Skipped %@: no earlier refill to repeat.": (
        "已跳过%@：没有可重复的上次补充。",
        "已略過%@：沒有可重複的上次補充。",
    ),
    "Piru is not tracking any stock yet.": (
        "Piru 还没有追踪任何库存。",
        "Piru 還沒有追蹤任何庫存。",
    ),
    "Piru no longer tracks these items.": (
        "Piru 已不再追踪这些项目。",
        "Piru 已不再追蹤這些項目。",
    ),
    "Enter an amount above zero.": ("请输入大于零的数量。", "請輸入大於零的數量。"),
    "Enter an amount for %@: it has no earlier refill to repeat.": (
        "请为%@输入数量：它没有可重复的上次补充。",
        "請為%@輸入數量：它沒有可重複的上次補充。",
    ),
    "Inventory Item": ("库存项目", "庫存項目"),
    "Amount on Hand": ("现有量", "現有量"),
    "Low on Stock": ("库存不足", "庫存不足"),
    "%@ on hand": ("现有 %@", "現有 %@"),
    "%@ on hand, low": ("现有 %@，库存不足", "現有 %@，庫存不足"),
    "Open Screen": ("打开页面", "開啟頁面"),
    "Navigation": ("导航", "導覽"),
    "Screen": ("页面", "頁面"),
    "Open ${screen}": ("打开${screen}", "開啟${screen}"),
    "%lld more": ("还有 %lld 项", "還有 %lld 項"),
    "%@ %@ remaining, %lld%% eliminated": (
        "剩余 %1$@ %2$@，已消除 %3$lld%%",
        "剩餘 %1$@ %2$@，已消除 %3$lld%%",
    ),
    "One standard drink": ("按 1 标准杯计", "按 1 標準杯計"),
    "Crushed (taken as immediate release)": ("碾碎服用（按速释计）", "磨碎服用（按速釋計）"),
    "%@ · crushed": ("%@ · 碾碎", "%@ · 磨碎"),
    "Search scope": ("搜索范围", "搜尋範圍"),
    "Dopamine stores": ("多巴胺储存", "多巴胺儲存"),
    "resting": ("静息", "靜息"),
    "full": ("充满", "充滿"),
    "Peaks about %@ after the first dose": ("约在首剂后 %@ 达到峰值", "約在首劑後 %@ 達到峰值"),
    "Lowest at %@ full, about %@ after the first dose": (
        "最低降至 %1$@，约在首剂后 %2$@",
        "最低降至 %1$@，約在首劑後 %2$@",
    ),
    "1 day ago": ("1 天前", "1 天前"),
    "Discard Note": ("放弃备注", "放棄備註"),
    "Discard Summary": ("放弃总结", "放棄總結"),
    "Add Session Note": ("添加场次备注", "新增場次備註"),
    "Add ${kind} to the latest session": ("为最近的场次添加${kind}", "為最近的場次新增${kind}"),
    "There is no session to add a note to yet.": (
        "还没有可以添加备注的场次。",
        "還沒有可以新增備註的場次。",
    ),
    "Note Kind": ("备注类型", "備註類型"),
    "Counted from your %@ dose": ("从你 %@ 的剂量起算", "從你 %@ 的劑量起算"),
    "^[%lld combination](inflect: true)": ("%lld 种组合", "%lld 種組合"),
    "Unlock to Open Your Journal": ("解锁后打开你的日记", "解鎖後開啟你的日記"),
    # Decoy Journal: the sensor the device has
    "Your passcode at the lock screen brings your journal back.": (
        "在锁定界面输入你的密码即可回到你的日记。",
        "在鎖定畫面輸入你的密碼即可回到你的日記。",
    ),
    "Face ID opens whichever journal is showing.": (
        "面容 ID 打开的是当前显示的那本日记。",
        "Face ID 開啟的是目前顯示的那本日記。",
    ),
    "Touch ID opens whichever journal is showing.": (
        "触控 ID 打开的是当前显示的那本日记。",
        "Touch ID 開啟的是目前顯示的那本日記。",
    ),
    "Optic ID opens whichever journal is showing.": (
        "视控 ID 打开的是当前显示的那本日记。",
        "Optic ID 開啟的是目前顯示的那本日記。",
    ),
    "Your fingerprint or face opens whichever journal is showing.": (
        "你的指纹或面部打开的是当前显示的那本日记。",
        "你的指紋或臉部開啟的是目前顯示的那本日記。",
    ),
    # App Lock: the pad's short biometric label
    "Biometrics": ("生物识别", "生物辨識"),
    # The drawn story on "How this works".
    "Previous step": ("上一步", "上一步"),
    "Next step": ("下一步", "下一步"),
    "Pause": ("暂停", "暫停"),
    "Play the explanation · %@": ("播放讲解 · %@", "播放講解 · %@"),
    "Replay": ("重播", "重播"),
    "Play": ("播放", "播放"),
    "Step": ("步骤", "步驟"),
    "what your brain is used to": ("大脑已适应的水平", "大腦已適應的水準"),
    "the gap": ("差距", "差距"),
    "Assumptions and limits": ("假设与局限", "假設與限制"),
    "Support Piru": ("支持 Piru", "支持 Piru"),
    "Ko-fi, Throne, Monero or Bitcoin": (
        "Ko-fi、Throne、门罗币或比特币",
        "Ko-fi、Throne、門羅幣或比特幣",
    ),
    "Piru is free, with no ads and no account. If it's useful to you, you can help keep it going.": (
        "Piru 免费，没有广告，也无需账号。如果它对你有用，你可以支持它继续开发。",
        "Piru 免費，沒有廣告，也無需帳號。如果它對你有用，你可以支持它繼續開發。",
    ),
    "GitHub": ("GitHub", "GitHub"),
    "Source code and contributions": ("源代码与贡献", "原始碼與貢獻"),
    "On X": ("在 X 上", "在 X 上"),
    "Rate Piru": ("为 Piru 评分", "為 Piru 評分"),
    "tab": ("片", "錠"),
    "tabs": ("片", "錠"),
    "cap": ("粒", "粒"),
    "caps": ("粒", "粒"),
    "drop": ("滴", "滴"),
    "drops": ("滴", "滴"),
    "units": ("单位", "單位"),
    # Backup to a folder and the Back Up Piru shortcut
    "Piru can't make a backup right now.": ("Piru 现在无法备份。", "Piru 現在無法備份。"),
    "This Folder Holds a Piru Backup": ("此文件夹已有 Piru 备份", "此資料夾已有 Piru 備份"),
    "Merge It, Then Back Up Here": ("先合并，再备份到这里", "先合併，再備份到這裡"),
    "Replace It": ("替换", "取代"),
    "Back Up Piru": ("备份 Piru", "備份 Piru"),
    "Unlock your iPhone to back up Piru.": (
        "请解锁 iPhone 以备份 Piru。",
        "請解鎖 iPhone 以備份 Piru。",
    ),
    # A plain import that would personalize library substances or change the source priority asks first
    "Import This File?": ("导入此文件？", "匯入此檔案？"),
    "This file has its own name, doses, duration or half-life for %@. Piru will show those in place of the library's.": (
        "这个文件为 %@ 带有自己的名称、剂量、持续时间或半衰期。Piru 会显示它们，而不是物质库中的数值。",
        "這個檔案為 %@ 帶有自己的名稱、劑量、持續時間或半衰期。Piru 會顯示它們，而不是物質庫中的數值。",
    ),
    "This file sets its own source priority. The doses, durations, classes and interactions Piru shows can change with it.": (
        "这个文件带有自己的来源优先级。Piru 显示的剂量、持续时间、类别和相互作用可能随之改变。",
        "這個檔案帶有自己的來源優先順序。Piru 顯示的劑量、持續時間、類別和交互作用可能隨之改變。",
    ),
    "On My iPhone": ("我的 iPhone", "我的 iPhone"),
    "On My iPad": ("我的 iPad", "我的 iPad"),
    # What device backups carry: the journal, the encrypted backup, or nothing
    "Nothing": ("无", "無"),
    "Settings Only": (
        "仅设置",
        "僅設定",
    ),
    "Unavailable": ("不可用", "無法使用"),
    # Effect Engine v2: Sleep Horizon, uncertainty bands, tolerance & updated story
    "Sleep Horizon": ("预计入睡时间", "預計入睡時間"),
    "+%@ later": ("推迟 %@", "推遲 %@"),
    "Typical range %@": ("常见范围 %@", "常見範圍 %@"),
    "Wakefulness stays active about %@ after Feeling settles.": (
        "在感受回落后，清醒感仍会持续约 %@。",
        "在感受回落後，清醒感仍會持續約 %@。",
    ),
    "Tolerance applied": ("已纳入耐受", "已納入耐受"),
    "Curves reflect your recent dose history.": (
        "曲线已结合你近期的用药记录。",
        "曲線已結合你近期的用藥記錄。",
    ),
    "Baseline": ("基线", "基線"),
    "Wakefulness": ("清醒感", "清醒感"),
    "Energy & Focus": ("精力与专注", "精力與專注"),
    "Dopamine & Stores": ("多巴胺与储备", "多巴胺與儲備"),
    "Calibration & Formulations": ("校准与剂型", "校準與劑型"),
    "Feeling tracks the gap between extracellular dopamine and a fast-adapting set-point, weighted by how quickly levels rise, plus releaser serotonin warmth and opioid liking.": (
        "感受追踪细胞外多巴胺与快速适应设定点之间的差值，并按上升速度加权，同时计入释放剂的血清素暖意与阿片类愉悦感。",
        "感受追蹤細胞外多巴胺與快速適應設定點之間的差值，並依上升速度加權，同時計入釋放劑的血清素暖意與鴉片類愉悅感。",
    ),
    "Energy follows cortical dopamine and norepinephrine with slower adaptation than Feeling, so therapeutic focus holds across extended-release schedules and declines steadily.": (
        "精力随皮层多巴胺与去甲肾上腺素变化，其适应速度慢于感受，因此缓释剂型的治疗性专注得以维持并平缓回落。",
        "精力隨皮質多巴胺與正腎上腺素變化，其適應速度慢於感受，因此緩釋劑型的治療性專注得以維持並平緩回落。",
    ),
    "Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and circadian rhythm) against autonomic wakefulness drive. Because wakefulness adapts far less than Feeling, sleep can stay pushed back hours after Feeling settles.": (
        "预计入睡时间将 Borbély 双过程睡眠模型（稳态睡眠压力与昼夜节律）与自主神经清醒驱动配对。由于清醒感的适应远弱于感受，即使感受已回落，入睡仍可能推迟数小时。",
        "預計入睡時間將 Borbély 雙過程睡眠模型（穩態睡眠壓力與晝夜節律）與自主神經清醒驅動配對。由於清醒感的適應遠弱於感受，即使感受已回落，入睡仍可能推遲數小時。",
    ),
    "Amphetamine-type releasers move dopamine out of storage vesicles into the cell and push it out through the dopamine transporter running in reverse, while reuptake blockers hold dopamine in the synapse without emptying stores.": (
        "苯丙胺类释放剂会将多巴胺从储存囊泡移入细胞内，再经反向运转的多巴胺转运体推出；而再摄取抑制剂则将多巴胺留在突触间隙，不会排空储存。",
        "安非他命類釋放劑會將多巴胺從儲存囊泡移入細胞內，再經反向運轉的多巴胺轉運體推出；而再攝取抑制劑則將多巴胺留在突觸間隙，不會排空儲存。",
    ),
    "Single clinical doses leave vesicular stores mostly full; sustained multi-day heavy dosing draws down a slower synthesis reserve.": (
        "单次临床剂量后囊泡储备大多仍充盈；持续多日大剂量用药才会消耗较慢的合成储备。",
        "單次臨床劑量後囊泡儲備大多仍充盈；持續多日大劑量用藥才會消耗較慢的合成儲備。",
    ),
    "The model is calibrated on human clinical curves for amphetamine, lisdexamfetamine, methylphenidate, 3-MMC, 2-MMC, and mephedrone, and incorporates manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Mydayis) plus adaptive tolerance from your logged history.": (
        "模型基于苯丙胺、利右苯丙胺、哌甲酯、3-MMC、2-MMC 与甲氧麻黄酮的人体临床曲线校准，并结合药厂缓释释放方案（Concerta、Adderall XR、Metadate CD、Ritalin LA、Mydayis）以及你记录的适应性耐受。",
        "模型基於安非他命、利右安非他命、派醋甲酯、3-MMC、2-MMC 與甲氧麻黃酮的人體臨床曲線校準，並結合藥廠緩釋釋放方案（Concerta、Adderall XR、Metadate CD、Ritalin LA、Mydayis）以及你記錄的適應性耐受。",
    ),
    "These curves illustrate model estimates. They do not measure your feelings, focus, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.": (
        "这些曲线仅展示模型估算结果，不能测量你的感受、专注度、睡眠、受损程度或身体安全。个体代谢与联合用药差异很大。",
        "這些曲線僅展示模型估算結果，不能測量你的感受、專注度、睡眠、受損程度或身體安全。個體代謝與聯合用藥差異很大。",
    ),
    "An example: one 40 mg dose of amphetamine by mouth at 08:00, as the model estimates it.": (
        "示例：按模型估算，08:00 口服一次 40 mg 苯丙胺。",
        "範例：依模型估算，08:00 口服一次 40 mg 安非他命。",
    ),
    "You take a dose. Dopamine rises and stays elevated for hours.": (
        "服下一次剂量后，多巴胺升高并持续高位达数小时。",
        "服下一次劑量後，多巴胺升高並持續高位達數小時。",
    ),
    "Your brain adapts toward that higher level.": (
        "大脑会逐渐向这个更高水平适应。",
        "大腦會逐漸向這個更高水準適應。",
    ),
    "Feeling tracks the gap above what your brain has adapted to.": (
        "感受追踪高于大脑已适应水平的那部分差值。",
        "感受追蹤高於大腦已適應水準的那部分差值。",
    ),
    "Body wakefulness adapts least of all, staying active about %@ after Feeling settles and setting your Sleep Horizon.": (
        "身体清醒感的适应最弱，在感受回落后仍持续约 %@，并决定你的预计入睡时间。",
        "身體清醒感的適應最弱，在感受回落後仍持續約 %@，並決定你的預計入睡時間。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, the second Feeling peak is %@ smaller, and sleep shifts %@ later.": (
        "在第 %lld 小时再服同剂量：多巴胺高出 %@，第二次感受峰值低了 %@，入睡再推迟 %@。",
        "在第 %lld 小時再服同劑量：多巴胺高出 %@，第二次感受峰值低了 %@，入睡再推遲 %@。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, Feeling rises %@ above the first peak, and sleep shifts %@ later.": (
        "在第 %lld 小时再服同剂量：多巴胺高出 %@，感受比首次峰值高出 %@，入睡再推迟 %@。",
        "在第 %lld 小時再服同劑量：多巴胺高出 %@，感受比首次峰值高出 %@，入睡再推遲 %@。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, Feeling matches the first peak, and sleep shifts %@ later.": (
        "在第 %lld 小时再服同剂量：多巴胺高出 %@，感受与首次峰值相当，入睡再推迟 %@。",
        "在第 %lld 小時再服同劑量：多巴胺高出 %@，感受與首次峰值相當，入睡再推遲 %@。",
    ),
    # 1.17: Your Devices, Sharing, Devices & Backup
    "“%@” on their phone": (
        "对方手机上的“%@”",
        "對方手機上的「%@」",
    ),
    "%@ · added by you": (
        "%@ · 由你添加",
        "%@ · 由你加入",
    ),
    "New Profile on This iPhone": (
        "在这台 iPhone 上新建个人资料",
        "在這支 iPhone 上新增個人檔案",
    ),
    "New Profile on This iPad": (
        "在这台 iPad 上新建个人资料",
        "在這部 iPad 上新增個人檔案",
    ),
    "New Profile on This Mac": (
        "在这台 Mac 上新建个人资料",
        "在這部 Mac 上新增個人檔案",
    ),
    "New Profile on This Phone": (
        "在这部手机上新建个人资料",
        "在這支手機上新增個人檔案",
    ),
    "Someone with Their Own Device": (
        "有自己设备的人",
        "有自己裝置的人",
    ),
    "Their Own Devices": (
        "在各自的设备上",
        "在各自的裝置上",
    ),
    "%@ is in Profiles now. No device was added.": (
        "“%@”现已在“个人资料”中。没有添加任何设备。",
        "「%@」現已在「個人檔案」中。沒有加入任何裝置。",
    ),
    "Sees nothing of your journal": (
        "看不到你的日记",
        "看不到你的日記",
    ),
    "Only in Your Journal": (
        "仅在你的日记中",
        "僅在你的日記中",
    ),
    "%@ needs your invite to add you back.": (
        "“%@”需要你的邀请才能添加你。",
        "「%@」需要你的邀請才能加入你。",
    ),
    "%@ is on a new phone or reinstalled Piru": (
        "“%@”换了新手机或重装了 Piru",
        "「%@」換了新手機或重新安裝了 Piru",
    ),
    "%@ is under Sharing now. No device was added.": (
        "“%@”现已在“共享”中。没有添加任何设备。",
        "「%@」現已在「共享」中。沒有加入任何裝置。",
    ),
    "%@ removed this device": (
        "“%@”移除了此设备",
        "「%@」移除了此裝置",
    ),
    "%@ Sees": (
        "“%@”可见的内容",
        "「%@」可看到的內容",
    ),
    "%@ Shares with You": (
        "“%@”与你共享的内容",
        "「%@」分享給你的內容",
    ),
    "%@ undid the merge": (
        "“%@”撤销了合并",
        "「%@」還原了合併",
    ),
    "%@. To undo, first remove %@ from your devices.": (
        "%@。如需撤销，请先从你的设备中移除 %@。",
        "%@。如要還原，請先從你的裝置中移除 %@。",
    ),
    "%@. You can undo until %@.": (
        "%@。%@ 前可以撤销。",
        "%@。%@ 前都可以還原。",
    ),
    "%@'s invite": (
        "“%@”的邀请",
        "「%@」的邀請",
    ),
    "%@'s invite has changed": (
        "“%@”的邀请已变更",
        "「%@」的邀請已變更",
    ),
    "%@'s invite has changed since you added them. Scan their invite again to keep sharing.": (
        "添加“%@”后，对方的邀请已变更。请重新扫描对方的邀请以继续共享。",
        "加入「%@」後，對方的邀請已變更。請重新掃描對方的邀請以繼續分享。",
    ),
    "%@'s journal is removed from this device. Entries you added to it stay, in a new profile.": (
        "“%@”的日记将从此设备移除。你添加到其中的记录会保留在一个新的个人资料中。",
        "「%@」的日記將從此裝置移除。你加入其中的記錄會保留在一個新的個人檔案中。",
    ),
    "^[%lld device](inflect: true)": (
        "%lld 台设备",
        "%lld 部裝置",
    ),
    "^[%lld medication](inflect: true)": (
        "%lld 项用药",
        "%lld 項用藥",
    ),
    "^[%lld session](inflect: true)": (
        "%lld 个场次",
        "%lld 個場次",
    ),
    "A backup is already in iCloud Drive": (
        "iCloud 云盘中已有备份",
        "iCloud 雲碟中已有備份",
    ),
    "A Piru file, spreadsheet, or encrypted backup": (
        "Piru 文件、电子表格或加密备份",
        "Piru 檔案、試算表或加密備份",
    ),
    "Add %@ Again": (
        "再次添加“%@”",
        "再次加入「%@」",
    ),
    "Add %@ again only if %@ is with you and you scanned it from their phone. An invite sent to you could be someone else's.": (
        "只有在“%@”就在你身边、且你是从对方手机上扫描的情况下，才再次添加“%@”。发给你的邀请可能来自别人。",
        "只有在「%@」就在你身邊、且你是從對方手機上掃描的情況下，才再次加入「%@」。傳給你的邀請可能來自別人。",
    ),
    "Add %@ to your devices?": (
        "要将“%@”添加到你的设备吗？",
        "要將「%@」加入你的裝置嗎？",
    ),
    "Add as %@": (
        "添加为“%@”",
        "加入為「%@」",
    ),
    "Add Someone": (
        "添加某人",
        "加入某人",
    ),
    "Add someone to share with": (
        "添加要共享的对象",
        "加入要分享的對象",
    ),
    "Add Them Automatically Again": (
        "重新自动添加",
        "重新自動加入",
    ),
    "Add This iPad": (
        "添加这台 iPad",
        "加入這部 iPad",
    ),
    "Add This iPhone": (
        "添加这台 iPhone",
        "加入這支 iPhone",
    ),
    "Add This Mac": (
        "添加这台 Mac",
        "加入這部 Mac",
    ),
    "Add This Phone": (
        "添加这部手机",
        "加入這支手機",
    ),
    "Added just now": (
        "刚刚添加",
        "剛剛加入",
    ),
    "Apart": (
        "不在身边",
        "不在身邊",
    ),
    "Apple backs up this device to iCloud or to a computer. Apple can read an iCloud backup unless Advanced Data Protection is on.": (
        "Apple 会将此设备备份到 iCloud 或电脑。除非开启了“高级数据保护”，否则 Apple 可以读取 iCloud 备份。",
        "Apple 會將此裝置備份到 iCloud 或電腦。除非開啟了「進階資料保護」，否則 Apple 可以讀取 iCloud 備份。",
    ),
    "Are both of these yours?": (
        "这两台设备都是你的吗？",
        "這兩部裝置都是你的嗎？",
    ),
    "Back Up To": (
        "备份到",
        "備份到",
    ),
    "Backed up %@": (
        "已于 %@ 备份",
        "已於 %@ 備份",
    ),
    "Backed up today, %@": (
        "今天 %@ 已备份",
        "今天 %@ 已備份",
    ),
    "Backed up yesterday, %@": (
        "昨天 %@ 已备份",
        "昨天 %@ 已備份",
    ),
    "Checking for saved copies…": (
        "正在查找已保存的副本…",
        "正在尋找已儲存的副本…",
    ),
    "Choose a Photo of Their Invite": (
        "选择对方邀请的照片",
        "選擇對方邀請的照片",
    ),
    "Choose What %@ Sees": (
        "选择“%@”可见的内容",
        "選擇「%@」可看到的內容",
    ),
    "Choose…": (
        "选择…",
        "選擇…",
    ),
    "Compare this with the code on %@'s phone, in person or on a call. If they match, nobody swapped your invites on the way.": (
        "当面或通话时，将它与“%@”手机上的代码对照。一致就说明你们的邀请在途中没有被调换。",
        "當面或通話時，將它與「%@」手機上的代碼對照。一致就表示你們的邀請在途中沒有被調換。",
    ),
    "Connect": (
        "连接",
        "連線",
    ),
    "Connect to %@?": (
        "要连接到“%@”吗？",
        "要連線到「%@」嗎？",
    ),
    "Connect with a Code": (
        "用代码连接",
        "用代碼連線",
    ),
    "Connected": (
        "已连接",
        "已連線",
    ),
    "Delete everything on this device?": (
        "要删除此设备上的所有数据吗？",
        "要刪除此裝置上的所有資料嗎？",
    ),
    "Delete Everything…": (
        "删除所有数据…",
        "刪除所有資料…",
    ),
    "Deleted on This Device": (
        "将从此设备删除",
        "將從此裝置刪除",
    ),
    "Device Backup": (
        "设备备份",
        "裝置備份",
    ),
    "Devices & Backup": (
        "设备与备份",
        "裝置與備份",
    ),
    "Don't Add": (
        "不添加",
        "不加入",
    ),
    "Don't use their code. A code merges their journal into yours.": (
        "不要使用对方的代码。代码会把对方的日记合并到你的日记中。",
        "不要使用對方的代碼。代碼會把對方的日記合併到你的日記中。",
    ),
    "Each change is signed with Ed25519 and encrypted with its own ChaCha20-Poly1305 key, which is encrypted to every receiving device with HPKE (X25519). A device's keys never leave it.": (
        "每项更改都用 Ed25519 签名，并用其专属的 ChaCha20-Poly1305 密钥加密；该密钥再通过 HPKE (X25519) 为每台接收设备加密。设备的密钥从不离开设备。",
        "每項變更都用 Ed25519 簽署，並用其專屬的 ChaCha20-Poly1305 金鑰加密；該金鑰再透過 HPKE (X25519) 為每部接收裝置加密。裝置的金鑰從不離開裝置。",
    ),
    "%@ opened your invite. Nothing is shared until you choose what.": (
        "%@打开了你的邀请。在你选择共享什么之前，不会共享任何内容。",
        "%@打開了你的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "Opened your invite": ("已打开你的邀请", "已開啟你的邀請"),
    "Each of you chooses what the other sees.": (
        "你们各自选择对方能看到什么。",
        "你們各自選擇對方能看到什麼。",
    ),
    "Encrypt It in Device Backup": (
        "在设备备份中加密",
        "在裝置備份中加密",
    ),
    "Encrypted backups open only with your Backup Key.": (
        "加密备份只能用你的备份密钥打开。",
        "加密備份只能用你的備份金鑰開啟。",
    ),
    "Encrypted backups open only with your passphrase.": (
        "加密备份只能用你的口令打开。",
        "加密備份只能用你的通行碼開啟。",
    ),
    "Encrypted end to end": (
        "端到端加密",
        "端對端加密",
    ),
    "Encrypted end to end.": (
        "端到端加密。",
        "端對端加密。",
    ),
    "Encrypted in %@ and %@.": (
        "已加密保存在 %@ 和 %@。",
        "已加密儲存在 %@ 和 %@。",
    ),
    "Encrypted in %@.": (
        "已加密保存在 %@。",
        "已加密儲存在 %@。",
    ),
    "Encrypted in a Folder": (
        "加密存于文件夹",
        "加密存於資料夾",
    ),
    "Encrypted in iCloud Drive": (
        "加密存于 iCloud 云盘",
        "加密存於 iCloud 雲碟",
    ),
    "Encrypted Journal": (
        "加密日记",
        "加密日記",
    ),
    "Encrypted with AES-256-GCM. Tampering is detected and refused.": (
        "采用 AES-256-GCM 加密。任何篡改都会被检测并拒绝。",
        "採用 AES-256-GCM 加密。任何竄改都會被偵測並拒絕。",
    ),
    "Encrypted. Only your Backup Key opens it.": (
        "已加密。只有你的备份密钥能打开。",
        "已加密。只有你的備份金鑰能開啟。",
    ),
    "Encrypted. Only your passphrase opens it.": (
        "已加密。只有你的口令能打开。",
        "已加密。只有你的通行碼能開啟。",
    ),
    "Ends sharing both ways and removes the sessions %@ sent you.": (
        "双向停止共享，并移除“%@”发给你的场次。",
        "雙向停止分享，並移除「%@」傳給你的場次。",
    ),
    "Every entry, session, and note.": (
        "每条记录、每个场次和每条备注。",
        "每筆記錄、每個場次和每則備註。",
    ),
    "Every entry, session, and note. %@ can add entries.": (
        "每条记录、每个场次和每条备注。“%@”可以添加记录。",
        "每筆記錄、每個場次和每則備註。「%@」可以加入記錄。",
    ),
    "Everything you log here from now on goes to the journal on %@ and its other devices.": (
        "从现在起，你在这里记录的所有内容都会进入“%@”及其其他设备上的日记。",
        "從現在起，你在這裡記錄的所有內容都會進入「%@」及其其他裝置上的日記。",
    ),
    "Exported files, Apple Health records, and Device Backup": (
        "已导出的文件、Apple 健康记录和设备备份",
        "已匯出的檔案、Apple 健康記錄和裝置備份",
    ),
    "For an Android phone, or a device on another Apple Account.": (
        "用于 Android 手机，或其他 Apple 账户上的设备。",
        "用於 Android 手機，或其他 Apple 帳號上的裝置。",
    ),
    "For another phone, a tablet, or a computer of yours.": (
        "用于你的另一部手机、平板或电脑。",
        "用於你的另一支手機、平板或電腦。",
    ),
    "Hasn't opened it yet": ("尚未打开", "尚未開啟"),
    "How Your Journal Is Protected": (
        "你的日记如何受到保护",
        "你的日記如何受到保護",
    ),
    "iCloud Drive": (
        "iCloud 云盘",
        "iCloud 雲碟",
    ),
    "In Device Backup": (
        "在设备备份中",
        "在裝置備份中",
    ),
    "Include in Device Backup": (
        "包含在设备备份中",
        "包含在裝置備份中",
    ),
    "It's on this device and your ^[%lld other device](inflect: true).": (
        "它在此设备和你的另外 %lld 台设备上。",
        "它在此裝置和你的另外 %lld 部裝置上。",
    ),
    "It's only on this device.": (
        "它只在此设备上。",
        "它只在此裝置上。",
    ),
    "Journals Merged": (
        "日记已合并",
        "日記已合併",
    ),
    "Your Apple Account has another journal": (
        "你的 Apple 账户里还有另一份日记",
        "你的 Apple 帳號裡還有另一份日記",
    ),
    "On %@ since %@.": ("在 %1$@ 上，自 %2$@ 起。", "在 %1$@ 上，自 %2$@ 起。"),
    "On %@.": ("在 %@ 上。", "在 %@ 上。"),
    "Waiting for your answer about the journal on your Apple Account.": (
        "正在等你决定如何处理 Apple 账户里的日记。",
        "正在等你決定如何處理 Apple 帳號裡的日記。",
    ),
    "Just the sessions you add %@ to.": (
        "仅限你添加了“%@”的场次。",
        "僅限你加入了「%@」的場次。",
    ),
    "Just the sessions you add %@ to. %@ can add entries to them.": (
        "仅限你添加了“%@”的场次。“%@”可以在其中添加记录。",
        "僅限你加入了「%@」的場次。「%@」可以在其中加入記錄。",
    ),
    "Keep the code open on your other device.": (
        "请在另一台设备上保持代码显示。",
        "請在另一部裝置上保持代碼顯示。",
    ),
    "Keep the Merged Journal": (
        "保留合并后的日记",
        "保留合併後的日記",
    ),
    "Keep Them Separate": (
        "保持分开",
        "保持分開",
    ),
    "Last Update": (
        "上次更新",
        "上次更新",
    ),
    "Leave %@'s Journal": (
        "退出“%@”的日记",
        "退出「%@」的日記",
    ),
    "Let %@ scan your invite too.": (
        "也让“%@”扫描你的邀请。",
        "也讓「%@」掃描你的邀請。",
    ),
    "Let %@ See Your Journal?": (
        "要让“%@”看到你的日记吗？",
        "要讓「%@」看到你的日記嗎？",
    ),
    "Medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies.": (
        "两边都有的用药、库存和快捷项会出现两次。每台设备都会在已保存的副本中保留一份之前的副本。",
        "兩邊都有的用藥、庫存和快捷項目會出現兩次。每部裝置都會在已儲存的副本中保留一份之前的副本。",
    ),
    "Merge Both Journals": (
        "合并两本日记",
        "合併兩本日記",
    ),
    "Merge Undone": (
        "已撤销合并",
        "已還原合併",
    ),
    "Merged with %@": (
        "已与 %@ 合并",
        "已與 %@ 合併",
    ),
    "Name on This iPad": (
        "在这台 iPad 上的名称",
        "在這部 iPad 上的名稱",
    ),
    "Name on This iPhone": (
        "在这台 iPhone 上的名称",
        "在這支 iPhone 上的名稱",
    ),
    "Name on This Mac": (
        "在这台 Mac 上的名称",
        "在這部 Mac 上的名稱",
    ),
    "Name on This Phone": (
        "在这部手机上的名称",
        "在這支手機上的名稱",
    ),
    "New devices need a code for now": (
        "新设备目前需要代码",
        "新裝置目前需要代碼",
    ),
    "No Invite Found": (
        "未找到邀请",
        "找不到邀請",
    ),
    "No other devices yet": (
        "还没有其他设备",
        "還沒有其他裝置",
    ),
    "No saved copies on this device.": (
        "此设备上没有已保存的副本。",
        "此裝置上沒有已儲存的副本。",
    ),
    "Not Affected": (
        "不受影响",
        "不受影響",
    ),
    "Sharing Ends With": ("将停止与以下用户共享", "將停止與以下使用者共享"),
    "Not backed up": (
        "未备份",
        "未備份",
    ),
    "Not backed up yet": (
        "尚未备份",
        "尚未備份",
    ),
    "Not Connected": (
        "未连接",
        "未連線",
    ),
    "Not Mine: Share Instead": (
        "不是我的：改为共享",
        "不是我的：改為分享",
    ),
    "Nothing shared": (
        "未共享任何内容",
        "未分享任何內容",
    ),
    "Nothing was added or shared. To connect, start again with a new code.": (
        "没有添加或共享任何内容。要连接，请用新代码重新开始。",
        "沒有加入或分享任何內容。要連線，請用新代碼重新開始。",
    ),
    "On a device that has your journal, open Settings ▸ Devices & Backup ▸ Your Devices in Piru and choose Connect with a Code.": (
        "在已有你的日记的设备上，打开 Piru 的“设置 ▸ 设备与备份 ▸ 你的设备”，然后选择“用代码连接”。",
        "在已有你的日記的裝置上，開啟 Piru 的「設定 ▸ 裝置與備份 ▸ 你的裝置」，然後選擇「用代碼連線」。",
    ),
    "On this device and %@. To undo, open Your Devices.": (
        "在此设备和 %@ 上。如需撤销，请打开“你的设备”。",
        "在此裝置和 %@ 上。如要還原，請開啟「你的裝置」。",
    ),
    "Only Sessions with %@": (
        "仅与“%@”的场次",
        "僅與「%@」的場次",
    ),
    "Only you see it. It stays even if %@ changes their own name.": (
        "只有你能看到。即使“%@”更改了自己的名字，它也会保留。",
        "只有你看得到。即使「%@」更改了自己的名字，它也會保留。",
    ),
    "Only your Backup Key opens it.": ("只有你的备份密钥能打开它。", "只有你的備份金鑰能開啟它。"),
    "Only your passphrase opens it.": ("只有你的口令能打开它。", "只有你的通行碼能開啟它。"),
    "Or type the code": (
        "或输入代码",
        "或輸入代碼",
    ),
    "Paste Their Invite": (
        "粘贴对方的邀请",
        "貼上對方的邀請",
    ),
    "Piru keeps a copy of your journal before it restores, merges or replaces it, and when it recovers a damaged file.": (
        "Piru 会在恢复、合并或替换日记之前，以及修复损坏的文件时，保留一份日记副本。",
        "Piru 會在還原、合併或取代日記之前，以及修復損壞的檔案時，保留一份日記副本。",
    ),
    "Piru, PsychonautWiki, spreadsheet, or encrypted backup": (
        "Piru、PsychonautWiki、电子表格或加密备份",
        "Piru、PsychonautWiki、試算表或加密備份",
    ),
    "Point the Camera app at their invite instead. It opens in Piru.": (
        "请改用“相机”App 对准对方的邀请，它会在 Piru 中打开。",
        "請改用「相機」App 對準對方的邀請，它會在 Piru 中開啟。",
    ),
    "Remove %@…": (
        "移除“%@”…",
        "移除「%@」…",
    ),
    "Remove This Device": (
        "移除此设备",
        "移除此裝置",
    ),
    "Remove this device from your devices?": (
        "要将此设备从你的设备中移除吗？",
        "要將此裝置從你的裝置中移除嗎？",
    ),
    "Remove This Device…": (
        "移除此设备…",
        "移除此裝置…",
    ),
    "Replace %@": (
        "替换“%@”",
        "取代「%@」",
    ),
    "Replace on This Device Only": (
        "仅在此设备上替换",
        "僅在此裝置上取代",
    ),
    "Replace only if %@ is with you.": (
        "只有在“%@”就在你身边时才替换。",
        "只有在「%@」就在你身邊時才取代。",
    ),
    "Replacing your journal on a restore puts the current one in Saved Copies first.": (
        "恢复时替换日记，会先把当前日记放入已保存的副本。",
        "還原時取代日記，會先把目前的日記放入已儲存的副本。",
    ),
    "Restore from iCloud Drive…": (
        "从 iCloud 云盘恢复…",
        "從 iCloud 雲碟還原…",
    ),
    "Restores keep a copy": (
        "恢复时会保留副本",
        "還原時會保留副本",
    ),
    "Saved Copies": (
        "已保存的副本",
        "已儲存的副本",
    ),
    "Saved each time you leave the app, encrypted with your Backup Key. Turning this off leaves the last backup in the folder. The **Back Up Piru** shortcut makes the same file for an automation.": (
        "每次离开 App 时保存，用你的备份密钥加密。关闭后，最后一份备份会留在文件夹中。**备份 Piru** 快捷指令会为自动化生成同一个文件。",
        "每次離開 App 時儲存，用你的備份金鑰加密。關閉後，最後一份備份會留在資料夾中。**備份 Piru** 捷徑會為自動化產生同一個檔案。",
    ),
    "Scan Their Invite": (
        "扫描对方的邀请",
        "掃描對方的邀請",
    ),
    "Sees everything": (
        "可看到全部",
        "可看到全部",
    ),
    "Sees sessions with them": (
        "可看到与对方的场次",
        "可看到與對方的場次",
    ),
    "Send My Invite": (
        "发送我的邀请",
        "傳送我的邀請",
    ),
    "Sends your doses, notes and body weight from this session, encrypted so only they can open it.": (
        "发送你在此场次中的剂量、备注和体重，经过加密，只有对方能打开。",
        "傳送你在此場次中的劑量、備註和體重，經過加密，只有對方能開啟。",
    ),
    "Setting up another device of yours? %@": (
        "要设置你的另一台设备？%@",
        "要設定你的另一部裝置？%@",
    ),
    "Share Everything": (
        "共享全部",
        "分享全部",
    ),
    "Share Only Sessions with %@": (
        "仅共享与“%@”的场次",
        "僅分享與「%@」的場次",
    ),
    "Share with Someone Else": (
        "与其他人共享",
        "與其他人分享",
    ),
    "Shared with You": (
        "与你共享",
        "分享給你",
    ),
    "Sharing since %@. %@ can add entries to what you share.": (
        "自 %@ 起共享。“%@”可以在你共享的内容中添加记录。",
        "自 %@ 起分享。「%@」可以在你分享的內容中加入記錄。",
    ),
    "Show %@ My Invite": (
        "向“%@”出示我的邀请",
        "向「%@」出示我的邀請",
    ),
    "Show This Device's Code Instead": (
        "改为显示此设备的代码",
        "改為顯示此裝置的代碼",
    ),
    "Since a device was removed, devices on your Apple Account are no longer added automatically.": (
        "由于有设备被移除，你 Apple 账户上的设备不再自动添加。",
        "由於有裝置被移除，你 Apple 帳號上的裝置不再自動加入。",
    ),
    "Start Over": (
        "重新开始",
        "重新開始",
    ),
    "Start over on this device?": (
        "要在此设备上重新开始吗？",
        "要在此裝置上重新開始嗎？",
    ),
    "Start Over on This Device…": (
        "在此设备上重新开始…",
        "在此裝置上重新開始…",
    ),
    "Stop sharing with %@?": (
        "要停止与“%@”共享吗？",
        "要停止與「%@」分享嗎？",
    ),
    "That didn't work. Try again.": (
        "未成功。请重试。",
        "未成功。請再試一次。",
    ),
    "That didn't work. Unlock this device, check your connection and try again.": (
        "未成功。请解锁此设备、检查网络连接后重试。",
        "未成功。請解鎖此裝置、檢查網路連線後再試一次。",
    ),
    "That's your own invite. Scan theirs.": (
        "这是你自己的邀请。请扫描对方的。",
        "這是你自己的邀請。請掃描對方的。",
    ),
    "The backup in iCloud Drive will be permanently deleted. This cannot be undone.": (
        "iCloud 云盘中的备份将被永久删除。此操作无法撤销。",
        "iCloud 雲碟中的備份將被永久刪除。此操作無法復原。",
    ),
    "The check code shows here once %@ has your invite.": (
        "“%@”收到你的邀请后，校验码会显示在这里。",
        "「%@」收到你的邀請後，檢查碼會顯示在這裡。",
    ),
    "The copied text has no Piru invite in it.": (
        "复制的文本中没有 Piru 邀请。",
        "複製的文字中沒有 Piru 邀請。",
    ),
    "The device you removed also removed this one": (
        "你移除的设备也移除了这一台",
        "你移除的裝置也移除了這一部",
    ),
    "The Words Don't Match": (
        "这三个词不一致",
        "這三個詞不一致",
    ),
    "Theirs": (
        "对方的",
        "對方的",
    ),
    "This device is signed in to the same Apple Account.": (
        "此设备登录的是同一个 Apple 账户。",
        "此裝置登入的是同一個 Apple 帳號。",
    ),
    "This device stops sending to them first. Exported files, Apple Health records, and Device Backup stay too.": (
        "此设备会先停止向对方发送。已导出的文件、Apple 健康记录和设备备份也会保留。",
        "此裝置會先停止傳送給對方。已匯出的檔案、Apple 健康記錄和裝置備份也會保留。",
    ),
    "This device was removed from your devices": (
        "此设备已从你的设备中移除",
        "此裝置已從你的裝置中移除",
    ),
    "This invite comes from a different phone. Add it only if this %@ gave it to you.": (
        "这份邀请来自另一部手机。只有在这位“%@”亲自给你的情况下才添加。",
        "這份邀請來自另一支手機。只有在這位「%@」親自給你的情況下才加入。",
    ),
    "This iPad": (
        "这台 iPad",
        "這部 iPad",
    ),
    "This iPad only": (
        "仅这台 iPad",
        "僅這部 iPad",
    ),
    "This iPhone": (
        "这台 iPhone",
        "這支 iPhone",
    ),
    "This iPhone only": (
        "仅这台 iPhone",
        "僅這支 iPhone",
    ),
    "This Mac": (
        "这台 Mac",
        "這部 Mac",
    ),
    "This Mac only": (
        "仅这台 Mac",
        "僅這部 Mac",
    ),
    "This Phone": (
        "这部手机",
        "這支手機",
    ),
    "This Phone only": (
        "仅这部手机",
        "僅這支手機",
    ),
    "To add an iPhone, iPad, or Mac, open Piru on it. It finds this journal through your Apple Account.": (
        "要添加 iPhone、iPad 或 Mac，请在其上打开 Piru。它会通过你的 Apple 账户找到这本日记。",
        "要加入 iPhone、iPad 或 Mac，請在其上開啟 Piru。它會透過你的 Apple 帳號找到這本日記。",
    ),
    "To add another device, use Connect with a Code.": (
        "要添加其他设备，请使用“用代码连接”。",
        "要加入其他裝置，請使用「用代碼連線」。",
    ),
    "To let them see your journal, use Sharing.": (
        "要让对方看到你的日记，请使用“共享”。",
        "要讓對方看到你的日記，請使用「共享」。",
    ),
    "Today, %@": (
        "今天 %@",
        "今天 %@",
    ),
    "Together": (
        "在身边",
        "在身邊",
    ),
    "Turn Off": (
        "关闭",
        "關閉",
    ),
    "Undo Merge": (
        "撤销合并",
        "還原合併",
    ),
    "Undo the merge with %@?": (
        "要撤销与 %@ 的合并吗？",
        "要還原與 %@ 的合併嗎？",
    ),
    "Updated %@": (
        "%@更新",
        "%@更新",
    ),
    "Verify %@": (
        "验证“%@”",
        "驗證「%@」",
    ),
    "Where": (
        "在哪里",
        "在哪裡",
    ),
    "Yesterday, %@": (
        "昨天 %@",
        "昨天 %@",
    ),
    "You already have a %@": (
        "你已经有一位“%@”",
        "你已經有一位「%@」",
    ),
    "You already share with someone called %@": (
        "你已经在与名为“%@”的人共享",
        "你已經在與名為「%@」的人分享",
    ),
    "You see their journal": (
        "你可以看到对方的日记",
        "你可以看到對方的日記",
    ),
    "You see what %@ shared with you.": (
        "你可以看到“%@”与你共享的内容。",
        "你可以看到「%@」分享給你的內容。",
    ),
    "You share your journal with %@, and see what %@ shared with you.": (
        "你与“%@”共享你的日记，也能看到“%@”与你共享的内容。",
        "你與「%@」分享你的日記，也能看到「%@」分享給你的內容。",
    ),
    "You share your journal with %@.": (
        "你与“%@”共享你的日记。",
        "你與「%@」分享你的日記。",
    ),
    "You still get what %@ shares with you.": (
        "你仍会收到“%@”与你共享的内容。",
        "你仍會收到「%@」分享給你的內容。",
    ),
    "Your ^[%lld other device](inflect: true)": (
        "你的另外 %lld 台设备",
        "你的另外 %lld 部裝置",
    ),
    "Your devices": (
        "你的设备",
        "你的裝置",
    ),
    "Your entries are still here, and new ones stay on this device.": (
        "你的记录仍在这里，新记录会保留在此设备上。",
        "你的記錄仍在這裡，新記錄會保留在此裝置上。",
    ),
    "Your invite": (
        "你的邀请",
        "你的邀請",
    ),
    "Your journal is in Device Backup": (
        "你的日记在设备备份中",
        "你的日記在裝置備份中",
    ),
    "Your journal is not backed up": (
        "你的日记没有备份",
        "你的日記沒有備份",
    ),
    "Your journal is on your other devices": (
        "你的日记在你的其他设备上",
        "你的日記在你的其他裝置上",
    ),
    "Your journal is only on this device. Nothing is sent.": (
        "你的日记只在此设备上。不会发送任何内容。",
        "你的日記只在此裝置上。不會傳送任何內容。",
    ),
    "Your journal is removed from %@'s devices the next time %@ opens Piru. Entries %@ added stay with %@, and you still see %@'s journal.": (
        "“%@”下次打开 Piru 时，你的日记会从“%@”的设备上移除。“%@”添加的记录仍归“%@”所有，你也仍能看到“%@”的日记。",
        "「%@」下次開啟 Piru 時，你的日記會從「%@」的裝置上移除。「%@」加入的記錄仍歸「%@」所有，你也仍能看到「%@」的日記。",
    ),
    "Your journal is removed from %@'s devices the next time %@ opens Piru. Entries %@ added stay with %@.": (
        "“%@”下次打开 Piru 时，你的日记会从“%@”的设备上移除。“%@”添加的记录仍归“%@”所有。",
        "「%@」下次開啟 Piru 時，你的日記會從「%@」的裝置上移除。「%@」加入的記錄仍歸「%@」所有。",
    ),
    "Your journal, profiles, medications, inventory, and quick-log shortcuts": (
        "你的日记、个人资料、用药、库存和快捷记录快捷项",
        "你的日記、個人檔案、用藥、庫存和快捷記錄快捷項目",
    ),
    "Your preferences, without the journal.": (
        "你的偏好设置，不含日记。",
        "你的偏好設定，不含日記。",
    ),
    # Sharing: reminders to check on the people in a shared session
    "Check on Friends": ("确认朋友状态", "確認朋友狀態"),
    "Check on %@": ("确认%@的状态", "確認%@的狀態"),
    "Next reminder at %@.": ("下次提醒时间：%@。", "下次提醒時間：%@。"),
    "No reminders left for this session.": ("此场次没有后续提醒了。", "此場次沒有後續提醒了。"),
    # Sharing: Sharing Duration, a share that ends by itself
    "Sharing Duration": ("共享时长", "共享時長"),
    "Until Turned Off": ("直到关闭", "直到關閉"),
    "6 Hours": ("6 小时", "6 小時"),
    "12 Hours": ("12 小时", "12 小時"),
    "1 Day": ("1 天", "1 天"),
    "3 Days": ("3 天", "3 天"),
    "1 Week": ("1 周", "1 週"),
    "Until %@": ("直到 %@", "直到 %@"),
    # Sharing: who a session is with, from the log sheet
    "With": ("和", "和"),
    "Who's With You": ("谁和你在一起", "誰和你在一起"),
    "Ask About Sessions Together": ("询问是否一起的场次", "詢問是否一起的場次"),
    # Sharing: who a session was with
    "Is your current session with %@?": (
        "你当前的场次是和%@一起吗？",
        "你目前的場次是和%@一起嗎？",
    ),
    "Yes": ("是", "是"),
    "No": ("否", "否"),
    "What they logged around this time shows on the session's graph.": (
        "对方在这段时间前后记录的内容会显示在此场次的图表上。",
        "對方在這段時間前後記錄的內容會顯示在此場次的圖表上。",
    ),
    # Sharing: everyone on the session graph
    "Show Everyone on Graph": ("在图表上显示所有人", "在圖表上顯示所有人"),
    "Shows or hides their curves on the graph": (
        "在图表上显示或隐藏对方的曲线",
        "在圖表上顯示或隱藏對方的曲線",
    ),
    # Sharing: Always Together
    "Always Together": (
        "始终在一起",
        "始終在一起",
    ),
    "Every entry, session, and note, and %@'s doses show in your sessions from the same time.": (
        "每条记录、每个场次和每条备注，且“%@”同一时间的剂量会显示在你的场次中。",
        "每筆記錄、每個場次和每則備註，且「%@」同一時間的劑量會顯示在你的場次中。",
    ),
    "%@'s doses show in your sessions once %@'s journal is shared with you.": (
        "“%@”的日记共享给你后，“%@”的剂量就会显示在你的场次中。",
        "「%@」的日記分享給你後，「%@」的劑量就會顯示在你的場次中。",
    ),
    "Always together": (
        "始终在一起",
        "始終在一起",
    ),
    # Devices & Backup ▸ Server: Piru's server or your own
    "Server": ("服务器", "伺服器"),
    "Your Own": ("你自己的", "你自己的"),
    "Not Set": ("未设置", "未設定"),
    "Address": ("地址", "位址"),
    "Checking…": ("正在检查…", "正在檢查…"),
    "Another Server": ("另一台服务器", "另一台伺服器"),
    "Server: %@": ("服务器：%@", "伺服器：%@"),
    "This device's server address was lost. Enter it again, or choose Piru.": (
        "此设备的服务器地址已丢失。请重新输入，或选择 Piru。",
        "此裝置的伺服器位址已遺失。請重新輸入，或選擇 Piru。",
    ),
    "The server passes your journal between your devices and to the people you share with. Your journal is encrypted before it leaves this device, and no server can read it.": (
        "服务器在你的设备之间传递你的日记，并把它传给你共享的对象。日记在离开此设备前就已加密，任何服务器都无法读取。",
        "伺服器在你的裝置之間傳遞你的日記，並把它傳給你分享的對象。日記在離開此裝置前就已加密，任何伺服器都無法讀取。",
    ),
    "Connected to %@. On your own server, changes arrive when you open Piru. Your other devices need the same server.": (
        "已连接到 %@。使用你自己的服务器时，更改会在你打开 Piru 时送达。你的其他设备需要使用同一台服务器。",
        "已連線到 %@。使用你自己的伺服器時，變更會在你開啟 Piru 時送達。你的其他裝置需要使用同一台伺服器。",
    ),
    "The name of a server that runs Piru's relay, like relay.example.org.": (
        "运行 Piru 中继程序的服务器的名称，例如 relay.example.org。",
        "執行 Piru 中繼程式的伺服器的名稱，例如 relay.example.org。",
    ),
    "To change the server, stop sharing with %@ first. Sharing works between people on the same server.": (
        "要更换服务器，请先停止与 %@ 共享。共享只能在使用同一台服务器的人之间进行。",
        "要更換伺服器，請先停止與 %@ 分享。共享只能在使用同一台伺服器的人之間進行。",
    ),
    "Use the server's name. Piru can't check the certificate of an IP address.": (
        "请使用服务器的名称。Piru 无法验证 IP 地址的证书。",
        "請使用伺服器的名稱。Piru 無法驗證 IP 位址的憑證。",
    ),
    "Enter the server's name, like relay.example.org.": (
        "请输入服务器的名称，例如 relay.example.org。",
        "請輸入伺服器的名稱，例如 relay.example.org。",
    ),
    "Change Server…": ("更改服务器…", "更改伺服器…"),
    "Encrypted on %@.": ("已加密保存在 %@ 上。", "已加密儲存在 %@ 上。"),
    "Encrypted on Your Server": ("加密存于你的服务器", "加密存於你的伺服器"),
    "Enter the server's address, like backup.example.org.": (
        "请输入服务器的地址，例如 backup.example.org。",
        "請輸入伺服器的位址，例如 backup.example.org。",
    ),
    "Enter the server's password again to keep backing up.": (
        "请重新输入服务器的密码以继续备份。",
        "請重新輸入伺服器的密碼以繼續備份。",
    ),
    "Password": ("密码", "密碼"),
    "Restore from Your Server…": ("从你的服务器恢复…", "從你的伺服器還原…"),
    "Saved each time you leave the app, encrypted on this device first. Turning this off leaves the last backup on the server.": (
        "每次你离开应用时保存，并先在此设备上加密。关闭后，最后一份备份会留在服务器上。",
        "每次你離開應用程式時儲存，並先在此裝置上加密。關閉後，最後一份備份會留在伺服器上。",
    ),
    "The server has no room for the backup.": (
        "服务器没有空间存放备份。",
        "伺服器沒有空間存放備份。",
    ),
    "The server refused the backup (error %lld).": (
        "服务器拒绝了备份（错误 %lld）。",
        "伺服器拒絕了備份（錯誤 %lld）。",
    ),
    "There's no Piru backup on the server.": (
        "服务器上没有 Piru 备份。",
        "伺服器上沒有 Piru 備份。",
    ),
    "This Server Holds a Piru Backup": ("此服务器上已有 Piru 备份", "此伺服器上已有 Piru 備份"),
    "Turn Off Server Backup": ("关闭服务器备份", "關閉伺服器備份"),
    "Any WebDAV server works: Nextcloud, a NAS, or [piru-backup](https://github.com/kageroumado/piru-backup), which you can run yourself. Your journal is encrypted before it leaves this device, and the server can't read it.": (
        "任何 WebDAV 服务器都可以：Nextcloud、NAS，或你可以自己运行的 [piru-backup](https://github.com/kageroumado/piru-backup)。日记在离开此设备前就已加密，服务器无法读取。",
        "任何 WebDAV 伺服器都可以：Nextcloud、NAS，或你可以自己執行的 [piru-backup](https://github.com/kageroumado/piru-backup)。日記在離開此裝置前就已加密，伺服器無法讀取。",
    ),
    "%@ has a certificate this device doesn't trust.": (
        "%@ 的证书不受此设备信任。",
        "%@ 的憑證不受此裝置信任。",
    ),
    "%@ is not a Piru server.": ("%@ 不是 Piru 服务器。", "%@ 不是 Piru 伺服器。"),
    "The server at %@ is too old for this version of Piru. Update it, then connect again.": (
        "%@ 上的服务器版本太旧，无法配合当前版本的 Piru 使用。请先更新它，然后重新连接。",
        "%@ 上的伺服器版本太舊，無法搭配目前版本的 Piru 使用。請先更新它，然後重新連線。",
    ),
    "The server at %@ is set up under another address.": (
        "%@ 上的服务器是按另一个地址设置的。",
        "%@ 上的伺服器是以另一個位址設定的。",
    ),
    "The server wasn't changed. Try again.": (
        "服务器未更换。请重试。",
        "伺服器未更換。請再試一次。",
    ),
    "This code is from a device that uses Piru's server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server.": (
        "这个代码来自一台使用 Piru 服务器的设备。要连接这两台设备，请在两台设备的“设置 ▸ 设备与备份 ▸ 服务器”中选择同一台服务器。",
        "這個代碼來自一部使用 Piru 伺服器的裝置。要連線這兩部裝置，請在兩部裝置的「設定 ▸ 裝置與備份 ▸ 伺服器」中選擇同一台伺服器。",
    ),
    "This code is from a device that uses its own server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server. The other device shows its server under the code.": (
        "这个代码来自一台使用自己服务器的设备。要连接这两台设备，请在两台设备的“设置 ▸ 设备与备份 ▸ 服务器”中选择同一台服务器。另一台设备会在代码下方显示它的服务器。",
        "這個代碼來自一部使用自己伺服器的裝置。要連線這兩部裝置，請在兩部裝置的「設定 ▸ 裝置與備份 ▸ 伺服器」中選擇同一台伺服器。另一部裝置會在代碼下方顯示它的伺服器。",
    ),
    "This invite is from someone who uses another server. Sharing works between people on the same server.": (
        "这份邀请来自使用另一台服务器的人。共享只能在使用同一台服务器的人之间进行。",
        "這份邀請來自使用另一台伺服器的人。共享只能在使用同一台伺服器的人之間進行。",
    ),
    "Change the server?": ("要更换服务器吗？", "要更換伺服器嗎？"),
    "Change Server": ("更换服务器", "更換伺服器"),
    # Usage: sections, their groups and Edit Sections
    "Avg.": ("平均", "平均"),
    "Longest break %@": ("最长间断 %@", "最長間斷 %@"),
    "Apple Health, last %@": ("Apple 健康，最近 %@", "Apple 健康，最近 %@"),
    "Hour by weekday": ("各星期的时段分布", "各星期的時段分佈"),
    "Hours by substance": ("各物质的时段分布", "各物質的時段分佈"),
    "First and last dose": ("首次与末次剂量", "首次與末次劑量"),
    "Substance timeline": ("物质时间轴", "物質時間軸"),
    "Time between": ("使用间隔", "使用間隔"),
    "Days in a row": ("连续天数", "連續天數"),
    "Classes over time": ("类别随时间变化", "類別隨時間變化"),
    "Amounts": ("摄入量", "攝入量"),
    "Doses in a day": ("每日剂量次数", "每日劑量次數"),
    "What comes first": ("先后顺序", "先後順序"),
    "Substances in a day": ("每日物质数", "每日物質數"),
    "How sessions felt": ("场次感受", "場次感受"),
    "Heart rate after a dose": ("用药后心率", "用藥後心率"),
    "With food": ("进食状态", "進食狀態"),
    "Places": ("地点", "地點"),
    "Injection sites": ("注射部位", "注射部位"),
    "Entries, substances and the daily average": ("记录、物质与日均值", "記錄、物質與日均值"),
    "Which hours of which weekdays": ("星期几的哪些时段", "星期幾的哪些時段"),
    "When a day with a substance starts and ends": (
        "使用某物质的一天从何时开始、到何时结束",
        "使用某物質的一天從何時開始、到何時結束",
    ),
    "When each substance was in use": ("各物质的使用时期", "各物質的使用時期"),
    "How often each substance is logged, over time": (
        "各物质记录频率随时间的变化",
        "各物質記錄頻率隨時間的變化",
    ),
    "The longest stretch of consecutive days": ("最长的连续天数", "最長的連續天數"),
    "How the mix of classes shifts": ("各类别占比的变化", "各類別占比的變化"),
    "The amounts actually taken": ("实际摄入的量", "實際攝入的量"),
    "The most-logged substances and their routes": (
        "记录最多的物质及其给药途径",
        "記錄最多的物質及其給藥途徑",
    ),
    "Which substances share a day": ("哪些物质出现在同一天", "哪些物質出現在同一天"),
    "Which of a pair is taken first": ("两种物质中哪种先用", "兩種物質中哪種先用"),
    "How many substances share a day": ("同一天有几种物质", "同一天有幾種物質"),
    "Doses on an empty stomach or with a meal": ("空腹或随餐的剂量", "空腹或隨餐的劑量"),
    "Where doses were logged": ("剂量的记录地点", "劑量的記錄地點"),
    "Which injection sites were used": ("用过哪些注射部位", "用過哪些注射部位"),
    "How often": ("频率", "頻率"),
    "How much": ("用量", "用量"),
    "Logged with": ("一并记录", "一併記錄"),
    "Needs 2 substances with 5 entries each": (
        "需要 2 种物质各有 5 条记录",
        "需要 2 種物質各有 5 筆記錄",
    ),
    "Needs a substance logged on 5 days": (
        "需要某种物质有 5 天的记录",
        "需要某種物質有 5 天的記錄",
    ),
    "Needs 2 substances and a range of 7 days": (
        "需要 2 种物质和 7 天的时间范围",
        "需要 2 種物質和 7 天的時間範圍",
    ),
    "Needs a substance logged on 4 days": (
        "需要某种物质有 4 天的记录",
        "需要某種物質有 4 天的記錄",
    ),
    "Needs a substance logged 3 days in a row": (
        "需要某种物质连续 3 天有记录",
        "需要某種物質連續 3 天有記錄",
    ),
    "Needs entries in 2 classes": ("需要 2 个类别的记录", "需要 2 個類別的記錄"),
    "Needs a dose of a substance with known dose levels": (
        "需要有已知剂量档位的物质的剂量记录",
        "需要有已知劑量檔位的物質的劑量記錄",
    ),
    "Needs 5 doses of a substance with an amount": (
        "需要某种物质有 5 次带用量的剂量",
        "需要某種物質有 5 次帶用量的劑量",
    ),
    "Needs a substance logged twice a day on 3 days": (
        "需要某种物质有 3 天一天记录 2 次",
        "需要某種物質有 3 天一天記錄 2 次",
    ),
    "Needs 2 substances logged on the same day": (
        "需要同一天记录 2 种物质",
        "需要同一天記錄 2 種物質",
    ),
    "Needs 2 substances logged within 6 hours of each other on 5 days": (
        "需要有 5 天，2 种物质的记录相隔不超过 6 小时",
        "需要有 5 天，2 種物質的記錄相隔不超過 6 小時",
    ),
    "Needs 7 days with entries": ("需要 7 天有记录", "需要 7 天有記錄"),
    "Needs 5 sessions": ("需要 5 个场次", "需要 5 個場次"),
    "Needs 6 check-ins rating mood or energy after one substance": (
        "需要在使用某种物质后有 6 次带心情或精力评分的状态确认",
        "需要在使用某種物質後有 6 次帶心情或精力評分的狀態確認",
    ),
    "Needs Apple Health heart rate around 5 doses of a substance": (
        "需要某种物质 5 次剂量前后的 Apple 健康心率数据",
        "需要某種物質 5 次劑量前後的 Apple 健康心率資料",
    ),
    "Needs 5 entries with a tag": ("需要 5 条带标签的记录", "需要 5 筆帶標籤的記錄"),
    "Needs 5 entries with a meal state": ("需要 5 条带进食状态的记录", "需要 5 筆帶進食狀態的記錄"),
    "Needs 5 entries with a place": ("需要 5 条带地点的记录", "需要 5 筆帶地點的記錄"),
    "Needs 5 entries with an injection site": (
        "需要 5 条带注射部位的记录",
        "需要 5 筆帶注射部位的記錄",
    ),
    "%@ to %@": ("%@ 至 %@", "%@ 至 %@"),
    "%@ bpm": ("%@ bpm", "%@ bpm"),
    "Show %lld of %lld": ("显示 %lld / %lld", "顯示 %lld / %lld"),
    "No entries in this class": ("此类别下没有记录", "此類別下沒有記錄"),
    "Busiest: %@": ("最密集：%@", "最密集：%@"),
    "%@ mostly around %@": ("%@ 多在 %@前后", "%@ 多在 %@前後"),
    "Around %@": ("约 %@", "約 %@"),
    "%@, from %@ to %@": ("%@，从 %@ 至 %@", "%@，從 %@ 至 %@"),
    "Every day": ("每天", "每天"),
    "Every %@": ("每 %@", "每 %@"),
    "%@ · running now": ("%@ · 仍在持续", "%@ · 仍在持續"),
    "%@ · ended %@": ("%@ · 结束于 %@", "%@ · 結束於 %@"),
    "Usually %@": ("通常 %@", "通常 %@"),
    "4 in 5 doses were this amount": (
        "每 5 次剂量中有 4 次是这个用量",
        "每 5 次劑量中有 4 次是這個用量",
    ),
    "4 in 5 doses between %@ and %@": (
        "每 5 次剂量中有 4 次在 %@ 至 %@ 之间",
        "每 5 次劑量中有 4 次在 %@ 至 %@ 之間",
    ),
    "1 dose on a typical day": ("一般每天 1 次剂量", "一般每天 1 次劑量"),
    "%lld doses on a typical day": ("一般每天 %lld 次剂量", "一般每天 %lld 次劑量"),
    "Days by number of doses": ("按剂量次数统计的天数", "按劑量次數統計的天數"),
    "1 dose": ("1 次剂量", "1 次劑量"),
    "2 doses": ("2 次剂量", "2 次劑量"),
    "3 doses": ("3 次剂量", "3 次劑量"),
    "4 or more": ("4 次或更多", "4 次或更多"),
    "Wait before the next dose": ("距下一次剂量的间隔", "距下一次劑量的間隔"),
    "The next one usually %@ later": ("下一次通常在 %@ 后", "下一次通常在 %@ 後"),
    "%@ later · %lld of %lld days": ("%@ 后 · %lld / %lld 天", "%@ 後 · %lld / %lld 天"),
    "%@, then %@": ("先 %@，再 %@", "先 %@，再 %@"),
    "%@ later, on %lld of %lld days": (
        "%1$@ 后，%3$lld 天中有 %2$lld 天",
        "%1$@ 後，%3$lld 天中有 %2$lld 天",
    ),
    "1 substance on a typical day": ("一般每天 1 种物质", "一般每天 1 種物質"),
    "%lld substances on a typical day": ("一般每天 %lld 种物质", "一般每天 %lld 種物質"),
    "Most in one day: %lld · %@": ("单日最多：%lld 种 · %@", "單日最多：%lld 種 · %@"),
    "sessions": ("场次", "場次"),
    "typical length": ("一般时长", "一般時長"),
    "doses each": ("每场次剂量次数", "每場次劑量次數"),
    "Under 1 hour": ("不到 1 小时", "不到 1 小時"),
    "1 to 3 hours": ("1 至 3 小时", "1 至 3 小時"),
    "3 to 6 hours": ("3 至 6 小时", "3 至 6 小時"),
    "6 to 12 hours": ("6 至 12 小时", "6 至 12 小時"),
    "Over 12 hours": ("超过 12 小时", "超過 12 小時"),
    "Longest: %@ · %@": ("最长：%@ · %@", "最長：%@ · %@"),
    "%lld check-ins, by hours after the first dose": (
        "%lld 次状态确认，按首次剂量后的小时数",
        "%lld 次狀態確認，按首次劑量後的小時數",
    ),
    "Sessions by their highest Shulgin rating": (
        "按最高舒尔金评级统计的场次",
        "按最高舒爾金評級統計的場次",
    ),
    "Rating": ("评分", "評分"),
    "Series": ("系列", "數列"),
    "%@ typical · %lld doses": ("一般 %@ · %lld 次剂量", "一般 %@ · %lld 次劑量"),
    "Edit Sections": ("编辑板块", "編輯區塊"),
    "Mood highest %@ after the first dose": (
        "心情在首次剂量后 %@ 最高",
        "心情在首次劑量後 %@ 最高",
    ),
    "Energy highest %@ after the first dose": (
        "精力在首次剂量后 %@ 最高",
        "精力在首次劑量後 %@ 最高",
    ),
    "Last logged %@ ago": ("上次记录于 %@前", "上次記錄於 %@前"),
    "Half the days start within %@ of it": (
        "半数的日子在其前后 %@ 内开始",
        "半數的日子在其前後 %@ 內開始",
    ),
    "Presets": ("预设", "預設"),
    "Daily meds": ("日常用药", "日常用藥"),
    "Timing, days in a row, breaks, amounts and food": (
        "时间、连续天数、间隔、用量和饮食",
        "時間、連續天數、間隔、用量和飲食",
    ),
    "Combinations, order, length, mood and heart rate": (
        "组合、先后顺序、时长、心情和心率",
        "組合、先後順序、時長、心情和心率",
    ),
    "relativeAmount.form": ("%2$@ · %1$@", "%2$@ · %1$@"),
    "A little": ("一点点", "一點點"),
    "A bit less": ("少一些", "少一些"),
    "Usual": ("和平时一样", "和平時一樣"),
    "A bit more": ("多一些", "多一些"),
    "A lot": ("很多", "很多"),
    "About %@ %@": ("约 %@ %@", "約 %@ %@"),
    "Add “%@”": ("添加“%@”", "新增「%@」"),
    "Choose Another File": ("选择其他文件", "選擇其他檔案"),
    "Importing…": ("正在导入…", "正在匯入…"),
    "Single": ("单份", "單份"),
    "Double": ("双份", "雙份"),
    "Size": ("杯量", "杯量"),
    "Coffee & Tea": ("咖啡和茶", "咖啡和茶"),
    "Medication": ("药物", "藥物"),
    "Hormones": ("激素", "荷爾蒙"),
    "Everything Else": ("其他一切", "其他一切"),
    "Something Else": ("其他", "其他"),
    "Cigarette": ("香烟", "香菸"),
    "Vape": ("电子烟", "電子菸"),
    "Joint": ("大麻卷烟", "大麻捲菸"),
    "Hookah": ("水烟", "水菸"),
    "Log %lld": ("记录 %lld 项", "記錄 %lld 項"),
    "Logged": ("已记录", "已記錄"),
    "cigarette": ("支香烟", "支香菸"),
    "cigarettes": ("支香烟", "支香菸"),
    "joint": ("支大麻卷烟", "支大麻捲菸"),
    "joints": ("支大麻卷烟", "支大麻捲菸"),
    "bowl": ("斗", "斗"),
    "bowls": ("斗", "斗"),
    "hit": ("口", "口"),
    "hits": ("口", "口"),
    "puff": ("口", "口"),
    "puffs": ("口", "口"),
    "pouch": ("袋", "袋"),
    "pouches": ("袋", "袋"),
    "vape": ("电子烟", "電子菸"),
    "hookah": ("水烟", "水菸"),
    "Common in France": ("法国常见药", "法國常見藥"),
    "Common in the US": ("美国常见药", "美國常見藥"),
    "DrugsPRO": ("DrugsPRO", "DrugsPRO"),
    "PsyLog": ("PsyLog", "PsyLog"),
    "PsychonautWiki Journal": ("PsychonautWiki Journal", "PsychonautWiki Journal"),
    "Piru on Another Device": ("另一台设备上的 Piru", "另一部裝置上的 Piru"),
    "Every few days": ("每隔几天", "每隔幾天"),
    "How Often": ("频率", "頻率"),
    "Remove Time": ("移除时间", "移除時間"),
    "Export your journal and save the file": ("导出你的日记并保存文件", "匯出你的日記並儲存檔案"),
    "Export your journal in DrugsPRO": ("在 DrugsPRO 中导出你的日记", "在 DrugsPRO 中匯出你的日記"),
    "Save the file": ("保存文件", "儲存檔案"),
    "Open Settings in PsyLog": ("打开 PsyLog 的设置", "開啟 PsyLog 的設定"),
    "Find a substance": ("查找物质", "尋找物質"),
    "Hide Names in Reminders": ("在提醒中隐藏名称", "在提醒中隱藏名稱"),
    "Hide Substance Name": ("隐藏物质名称", "隱藏物質名稱"),
    "Open Piru on your other device": (
        "在你的另一台设备上打开 Piru",
        "在你的另一部裝置上開啟 Piru",
    ),
    "Remind Me %lld Times a Day": ("每天提醒我 %lld 次", "每天提醒我 %lld 次"),
    "Remind Me at %@": ("%@ 提醒我", "%@ 提醒我"),
    "Remind Me at %@ and %@": ("%@ 和 %@ 提醒我", "%@ 和 %@ 提醒我"),
    "Remind Me on Dose Days": ("在用药日提醒我", "在用藥日提醒我"),
    "Route: %@": ("给药途径：%@", "給藥途徑：%@"),
    "Switches between logged routes for this substance": (
        "在该物质已记录过的给药途径之间切换",
        "在該物質已記錄過的給藥途徑之間切換",
    ),
    "Set Up %@": ("设置 %@", "設定 %@"),
    "Since %@": ("自 %@ 起", "自 %@ 起"),
    "Still need to log it?": ("还需要记录吗？", "還需要記錄嗎？"),
    "Time for your dose": ("到用药时间了", "到用藥時間了"),
    "Weight": ("按重量", "按重量"),
    "Where is your journal?": ("你的日记在哪里？", "你的日記在哪裡？"),
    "Which medication?": ("哪种药物？", "哪種藥物？"),
    "Which supplement?": ("哪种补充剂？", "哪種補充劑？"),
    "^[%lld note](inflect: true)": ("%lld 条备注", "%lld 則備註"),
    "Log %lld Entries": ("添加 %lld 条记录", "新增 %lld 筆記錄"),
    "Log for %@": ("为%@添加记录", "為%@新增記錄"),
    "Choose a Strength": ("选择规格", "選擇規格"),
    "Log 1 entry": ("添加 1 条记录", "新增 1 筆記錄"),
    "Log 1 drink": ("记录 1 杯", "記錄 1 杯"),
    "My Med": ("我的用药", "我的用藥"),
    "Log %lld entries": ("添加 %lld 条记录", "新增 %lld 筆記錄"),
    "Log %lld entries for %@": ("为%2$@添加 %1$lld 条记录", "為%2$@新增 %1$lld 筆記錄"),
    "in %@": ("%@ 后", "%@ 後"),
    "Gabapentinoid": ("加巴喷丁类", "加巴噴丁類"),
    "α2δ ligands: gabapentin, pregabalin, phenibut.": (
        "α2δ 配体：加巴喷丁、普瑞巴林、菲尼布特。",
        "α2δ 配體：加巴噴丁、普瑞巴林、菲尼布特。",
    ),
    "Shown with this correction in the item's history.": (
        "会与这次更正一起显示在该物品的历史记录中。",
        "會與這次更正一起顯示在該物品的歷史紀錄中。",
    ),
    "Angel": ("天使", "天使"),
    "Angel Wings": ("天使翅膀", "天使翅膀"),
    "Autumn": ("秋色", "秋色"),
    "Backwards": ("反戴", "反戴"),
    "Bat Wings": ("蝙蝠翅膀", "蝙蝠翅膀"),
    "Beanie": ("毛线帽", "毛線帽"),
    "Bell Collar": ("铃铛项圈", "鈴鐺項圈"),
    "Beret": ("贝雷帽", "貝雷帽"),
    "Berry": ("莓红", "莓紅"),
    "Black": ("黑色", "黑色"),
    "Blue": ("蓝色", "藍色"),
    "Bow Tie": ("领结", "領結"),
    "Brown": ("棕色", "棕色"),
    "Bunny Ears": ("兔耳", "兔耳"),
    "Butterfly": ("蝴蝶", "蝴蝶"),
    "Cap": ("棒球帽", "棒球帽"),
    "Cape": ("披风", "披風"),
    "Cat Ears": ("猫耳", "貓耳"),
    "Cat Tail": ("猫尾", "貓尾"),
    "Classic": ("经典", "經典"),
    "Coral": ("珊瑚色", "珊瑚色"),
    "Crimson": ("绯红", "緋紅"),
    "Crown": ("皇冠", "皇冠"),
    "Curved Brim": ("弯檐", "彎簷"),
    "Daisies": ("雏菊", "雛菊"),
    "Dapper": ("绅士", "紳士"),
    "Denim": ("牛仔蓝", "丹寧藍"),
    "Devil Horns": ("恶魔角", "惡魔角"),
    "Devil Tail": ("恶魔尾巴", "惡魔尾巴"),
    "Face": ("脸部", "臉部"),
    "Fairy Wings": ("仙女翅膀", "仙女翅膀"),
    "Flat Brim": ("平檐", "平簷"),
    "Floating": ("漂浮", "漂浮"),
    "Flower Crown": ("花环", "花環"),
    "Frog Hat": ("青蛙帽", "青蛙帽"),
    "Garden": ("花园", "花園"),
    "Ginger": ("姜橘色", "薑橘色"),
    "Gold": ("金色", "金色"),
    "Graduation Cap": ("学士帽", "學士帽"),
    "Green": ("绿色", "綠色"),
    "Gray": ("灰色", "灰色"),
    "Halo": ("光环", "光環"),
    "Head": ("头部", "頭部"),
    "Headphones": ("耳机", "耳機"),
    "Heart Balloon": ("爱心气球", "愛心氣球"),
    "Heart Cheeks": ("爱心腮红", "愛心腮紅"),
    "Heart Glasses": ("爱心眼镜", "愛心眼鏡"),
    "Ice": ("冰蓝", "冰藍"),
    "Kitty": ("小猫", "小貓"),
    "Leaf": ("叶绿", "葉綠"),
    "Lilac": ("丁香紫", "丁香紫"),
    "Little Devil": ("小恶魔", "小惡魔"),
    "Match Piru": ("与 Piru 同色", "與 Piru 同色"),
    "Midnight": ("午夜蓝", "午夜藍"),
    "Mint": ("薄荷绿", "薄荷綠"),
    "Monocle": ("单片眼镜", "單片眼鏡"),
    "Music": ("音乐", "音樂"),
    "Music Notes": ("音符", "音符"),
    "Mustard": ("芥末黄", "芥末黃"),
    "Navy": ("藏青", "藏青"),
    "Neck": ("颈部", "頸部"),
    "Necktie": ("领带", "領帶"),
    "Nightcap": ("睡帽", "睡帽"),
    "Nurse": ("护士", "護士"),
    "Nurse Cap": ("护士帽", "護士帽"),
    "Oat": ("燕麦色", "燕麥色"),
    "Party": ("派对", "派對"),
    "Party Hat": ("派对帽", "派對帽"),
    "Peach": ("蜜桃色", "蜜桃色"),
    "Pearls": ("珍珠项链", "珍珠項鍊"),
    "Piece": ("单品", "單品"),
    "Pink": ("粉色", "粉色"),
    "Pixel Glasses": ("像素眼镜", "像素眼鏡"),
    "Red": ("红色", "紅色"),
    "Ribbon": ("蝴蝶结", "蝴蝶結"),
    "Rose Gold": ("玫瑰金", "玫瑰金"),
    "Roses": ("玫瑰花", "玫瑰花"),
    "Round Glasses": ("圆框眼镜", "圓框眼鏡"),
    "Sage": ("鼠尾草绿", "鼠尾草綠"),
    "Sakura": ("樱花粉", "櫻花粉"),
    "Santa Hat": ("圣诞帽", "聖誕帽"),
    "Scarf": ("围巾", "圍巾"),
    "Scholar": ("学者", "學者"),
    "Silver": ("银色", "銀色"),
    "Sky": ("天蓝", "天藍"),
    "Sparkles": ("星光", "星光"),
    "Sprout": ("小芽", "小芽"),
    "Star Sticker": ("星星贴纸", "星星貼紙"),
    "Stethoscope": ("听诊器", "聽診器"),
    "Straw Hat": ("草帽", "草帽"),
    "Sunset": ("日落色", "日落色"),
    "Surprise Me": ("随机搭配", "隨機搭配"),
    "Tail": ("尾巴", "尾巴"),
    "Took off %@ to make room.": ("为了腾出位置，已取下%@。", "為了騰出位置，已取下%@。"),
    "Top Hat": ("礼帽", "禮帽"),
    "Violets": ("紫罗兰花", "紫羅蘭花"),
    "White": ("白色", "白色"),
    "Wings": ("翅膀", "翅膀"),
    "Winter": ("冬日", "冬日"),
    "Witch": ("魔女", "魔女"),
    "Witch Hat": ("女巫帽", "女巫帽"),
    "“What Changed?” can then count from that day.": (
        "这样“有什么变化？”就能从那天开始计算。",
        "這樣「有什麼變化？」就能從那天開始計算。",
    ),
    "%lld missed": ("%lld 次漏服", "%lld 次漏服"),
    "Pages to go: %lld": ("还差 %lld 页", "還差 %lld 頁"),
    "%lld of %lld days": ("%2$lld 天中的 %1$lld 天", "%2$lld 天中的 %1$lld 天"),
    "%lld open": ("%lld 次待定", "%lld 次待定"),
    "%lld skipped": ("%lld 次跳过", "%lld 次跳過"),
    "%lld taken": ("%lld 次已服", "%lld 次已服"),
    "%lld taken · %lld skipped · %lld missed": (
        "已服 %lld · 跳过 %lld · 漏服 %lld",
        "已服 %lld · 跳過 %lld · 漏服 %lld",
    ),
    "4 Weeks": ("4 周", "4 週"),
    "A picture of Piru": ("Piru 的图片", "Piru 的圖片"),
    "About the same": ("差不多", "差不多"),
    "Add a Past Appointment": ("添加过去的就诊", "加入過去的就診"),
    "Add Appointment": ("添加就诊", "加入就診"),
    "Answer": ("回答", "回答"),
    "Answers": ("回答", "回答"),
    "Anything to remember?": ("有什么想记下的吗？", "有什麼想記下的嗎？"),
    "App Icon": ("App 图标", "App 圖示"),
    "Appetite": ("食欲", "食慾"),
    "Background": ("背景", "背景"),
    "Before": ("之前", "之前"),
    "Changes in Your Routine": ("用药安排的变化", "用藥安排的變化"),
    "Club": ("Club", "Club"),
    "Compare with the week before": ("与前一周比较", "與前一週比較"),
    "Compare your weeks": ("比较你的每一周", "比較你的每一週"),
    "Couldn’t Change the Icon": ("无法更改图标", "無法更改圖示"),
    "Delete Appointment": ("删除就诊", "刪除就診"),
    "Diary": ("手账", "手帳"),
    "Dress Piru": ("给 Piru 换装", "給 Piru 換裝"),
    "Empty": ("空白", "空白"),
    "Focus": ("专注", "專注"),
    "Focus with Piru": ("和 Piru 一起专注", "和 Piru 一起專注"),
    "Getting Started": ("开始做事", "開始做事"),
    "Good morning. How is it going?": ("早上好。感觉怎么样？", "早安。感覺怎麼樣？"),
    "Higher than before": ("比之前高", "比之前高"),
    "Honey": ("蜂蜜黄", "蜂蜜黃"),
    "How is the day going?": ("今天过得怎么样？", "今天過得怎麼樣？"),
    "How was today?": ("今天过得怎么样？", "今天過得怎麼樣？"),
    "I would like to ask": ("我想问", "我想問"),
    "Last Appointment": ("上次就诊", "上次就診"),
    "Lower than before": ("比之前低", "比之前低"),
    "Middle": ("中间值", "中間值"),
    "Middle %@, answers: %lld": ("中间值 %@，回答数：%lld", "中間值 %@，回答數：%lld"),
    "Names of Meds": ("药物名称", "藥物名稱"),
    "Next Appointment": ("下次就诊", "下次就診"),
    "No answers": ("没有回答", "沒有回答"),
    "No goal": ("不设目标", "不設目標"),
    "Original": ("原版", "原版"),
    "Outfit %lld": ("造型 %lld", "造型 %lld"),
    "Plain": ("纯色", "純色"),
    "Poor": ("差", "差"),
    "Questions": ("问题", "問題"),
    "Questions, and one page to bring": ("问题，以及带去的一页", "問題，以及帶去的一頁"),
    "Rainy Night": ("雨夜", "雨夜"),
    "Reading Room": ("书房", "書房"),
    "Renews until you cancel it in the App Store.": (
        "会自动续订，直到你在 App Store 中取消。",
        "會自動續訂，直到你在 App Store 中取消。",
    ),
    "Routine": ("用药安排", "用藥安排"),
    "Scattered": ("分散", "分散"),
    "Self-reported in Piru. Counts of my own answers, not a measurement and not medical advice.": (
        "由本人在 Piru 中记录。只是对我自己回答的统计，不是测量结果，也不是医疗建议。",
        "由本人在 Piru 中記錄。只是對我自己回答的統計，不是測量結果，也不是醫療建議。",
    ),
    "Share Piru": ("分享 Piru", "分享 Piru"),
    "Show Piru in the Journal": ("在日记中显示 Piru", "在日記中顯示 Piru"),
    "Since Appointment": ("就诊以来", "就診以來"),
    "Since my last appointment": ("自上次就诊以来", "自上次就診以來"),
    "Snow": ("雪白", "雪白"),
    "Stars": ("星空", "星空"),
    "Steady": ("稳定", "穩定"),
    "Stop": ("停止", "停止"),
    "This Week": ("本周", "本週"),
    "Time’s up": ("时间到", "時間到"),
    "Too few days to compare": ("天数太少，无法比较", "天數太少，無法比較"),
    "Trying on %@.": ("正在试穿%@。", "正在試穿%@。"),
    "Trying on %@. Pages to go: %lld": ("正在试穿%@，还差 %lld 页。", "正在試穿%@，還差 %lld 頁。"),
    "Wardrobe": ("衣橱", "衣櫥"),
    "Week": ("周", "週"),
    "Weekly Goal": ("每周目标", "每週目標"),
    "What changed": ("有什么变化", "有什麼變化"),
    "What Changed?": ("有什么变化？", "有什麼變化？"),
    "Window": ("窗边", "窗邊"),
    "Write Today’s Page": ("写今天的一页", "寫今天的一頁"),
    "Written": ("已写", "已寫"),
    # Onboarding unslop pass
    "iCloud Backup Found": (
        "发现 iCloud 备份",
        "找到 iCloud 備份",
    ),
    "Which hormone?": (
        "哪种激素？",
        "哪種荷爾蒙？",
    ),
    "Save Without Reminder": (
        "不设提醒直接保存",
        "不設提醒直接儲存",
    ),
    "Enter Amount": (
        "输入用量",
        "輸入用量",
    ),
    "Piru only sends reminders you set.": (
        "Piru 只会发送你设置的提醒。",
        "Piru 只會傳送你設定的提醒。",
    ),
    "Time to log %@.": (
        "该记录 %@ 了。",
        "該記錄 %@ 了。",
    ),
    "JSON or CSV File": (
        "JSON 或 CSV 文件",
        "JSON 或 CSV 檔案",
    ),
    "Open PsychonautWiki Journal, then go to Settings": (
        "打开 PsychonautWiki Journal，然后进入设置",
        "開啟 PsychonautWiki Journal，然後進入設定",
    ),
    "Tap Export Data and save the file": (
        "轻点 Export Data 并保存文件",
        "點一下 Export Data 並儲存檔案",
    ),
    "In Piru, open Settings ▸ Devices & Backup": (
        "在 Piru 中打开“设置 ▸ 设备与备份”",
        "在 Piru 中開啟「設定 ▸ 裝置與備份」",
    ),
    "JSON exports from Piru, PsychonautWiki Journal, PsyLog, or DrugsPRO": (
        "来自 Piru、PsychonautWiki Journal、PsyLog 或 DrugsPRO 的 JSON 导出文件",
        "來自 Piru、PsychonautWiki Journal、PsyLog 或 DrugsPRO 的 JSON 匯出檔案",
    ),
    "CSV or TSV spreadsheets (you'll map columns next)": (
        "CSV 或 TSV 表格（下一步将匹配各列）",
        "CSV 或 TSV 試算表（下一步會對應各欄）",
    ),
    "Choose the saved file below": (
        "在下方选择已保存的文件",
        "在下方選擇已儲存的檔案",
    ),
    "Choose File": (
        "选择文件",
        "選擇檔案",
    ),
    "No Entries Found": (
        "未找到记录",
        "找不到紀錄",
    ),
    "Journal Imported": (
        "日记已导入",
        "日記已匯入",
    ),
    "Doses": (
        "剂量",
        "劑量",
    ),
    "^[%lld unrecognized substance](inflect: true)": (
        "%lld 种未识别的物质",
        "%lld 種未識別的物質",
    ),
    "Kept as written": (
        "按原样保留",
        "依原樣保留",
    ),
    "End-to-end encrypted": (
        "端到端加密",
        "端對端加密",
    ),
    "Syncing journal…": (
        "正在同步日记…",
        "正在同步日記…",
    ),
    "Tap here any time to record what you've taken.": (
        "随时轻点这里记录你的摄入。",
        "隨時點一下這裡記錄你的攝入。",
    ),
    "Heavy sedation and blackout risk. High doses can suppress breathing and raise aspiration risk.": (
        "强镇静与断片风险。高剂量可能抑制呼吸并增加误吸风险。",
        "強鎮靜與斷片風險。高劑量可能抑制呼吸並增加誤吸風險。",
    ),
    "Heavy sedation and respiratory depression risk. High doses of alcohol and benzodiazepines can suppress breathing and airway reflexes.": (
        "强镇静与呼吸抑制风险。高剂量酒精与苯二氮䓬类药物联用可能抑制呼吸和气道反射。",
        "強鎮靜與呼吸抑制風險。高劑量酒精與苯二氮平類藥物併用可能抑制呼吸和氣道反射。",
    ),
    "Deep sedation and loss of coordination. Heavy doses raise unresponsiveness and aspiration risk.": (
        "深度镇静与协调能力丧失。高剂量会增加无反应和误吸风险。",
        "深度鎮靜與協調能力喪失。高劑量會增加無反應和誤吸風險。",
    ),
    "Compounded sedation and impaired coordination. High doses can slow breathing, especially alongside opioids.": (
        "镇静叠加与协调受损。高剂量可能减慢呼吸，尤其是与阿片类联用时。",
        "鎮靜疊加與協調受損。高劑量可能減慢呼吸，尤其是與鴉片類併用時。",
    ),
    "Full": ("完整", "完整"),
    "Medical": ("医疗", "醫療"),
    'No approved medicines or supplements match "%@".': (
        "没有与“%@”匹配的获批药物或补充剂。",
        "沒有與「%@」相符的核准藥物或補充劑。",
    ),
    "Switch to Full Catalog": ("切换到完整目录", "切換至完整目錄"),
    "Switch anytime in Library or Settings.": (
        "随时可在物质库或设置中切换。",
        "隨時可在物質庫或設定中切換。",
    ),
    # Over-time consumption duration logging
    "At once": ("一次性", "一次性"),
    "Over time": ("一段时间内", "一段時間內"),
    "Pick time range…": ("选择时间段…", "選擇時間範圍…"),
    "Timing": ("时间方式", "時間方式"),
    "Start now": ("现在开始", "現在開始"),
    "End now": ("现在结束", "現在結束"),
    "Starting now": ("从现在开始", "從現在開始"),
    "Ending now": ("到现在结束", "到現在結束"),
    "Anchor": ("基准", "基準"),
    "Add Duration": ("添加时长", "新增時長"),
    "Add Duration…": ("添加时长…", "新增時長…"),
    "Over-Time Durations": ("持续时长", "持續時長"),
    "Quick duration presets in the “Over time” section of the “Now” menu.": (
        "“现在”菜单中“一段时间内”分区的快捷时长预设。",
        "「現在」選單中「一段時間內」區塊的快捷時長預設。",
    ),
    "Customize quick offsets and over-time durations in the log time menu.": (
        "自定义记录时间菜单中的快捷回溯和持续时长预设。",
        "自訂記錄時間選單中的快捷回溯與持續時長預設。",
    ),
    "Consumed over time": ("分时段摄入", "分時段攝入"),
    "Consuming · %@ left": ("摄入中 · 剩余 %@", "攝入中 · 剩餘 %@"),
    "1 day": ("1 天", "1 天"),
    "Next %lld min": ("接下来 %lld 分钟", "接下來 %lld 分鐘"),
    "Next %lldh": ("接下来 %lld 小时", "接下來 %lld 小時"),
    "Next %lldh %lldm": ("接下来 %1$lld 小时 %2$lld 分钟", "接下來 %1$lld 小時 %2$lld 分鐘"),
    "Over %lld min": ("历时 %lld 分钟", "歷時 %lld 分鐘"),
    "Over %lldh": ("历时 %lld 小时", "歷時 %lld 小時"),
    "Over %lldh %lldm": ("历时 %1$lld 小时 %2$lld 分钟", "歷時 %1$lld 小時 %2$lld 分鐘"),
    "Last %lld min": ("过去 %lld 分钟", "過去 %lld 分鐘"),
    "Last %lldh": ("过去 %lld 小时", "過去 %lld 小時"),
    "Last %lldh %lldm": ("过去 %1$lld 小时 %2$lld 分钟", "過去 %1$lld 小時 %2$lld 分鐘"),
    "over %@": ("历时 %@", "歷時 %@"),
    "Not from stock": ("不计入库存", "不計入庫存"),
    "Keeps this dose out of your tracked inventory.": (
        "此剂量不会从追踪库存中扣除。",
        "此劑量不會從追蹤庫存中扣除。",
    ),
    "Adds to the %@ you already track.": ("会并入你已在追踪的 %@。", "會併入你已在追蹤的 %@。"),
    "Select Month…": ("选择月份…", "選擇月份…"),
    "Collapses to week strip": ("收起为周视图", "收合為週檢視"),
    "Expands to full month calendar": ("展开为完整月历", "展開為完整月曆"),
    "Previous Week": ("上一周", "上一週"),
    "Next Week": ("下一周", "下一週"),
    "Upcoming": ("尚未到来", "尚未到來"),
    "AM/PM": ("早/晚", "早/晚"),
    "Partial": ("部分已服", "部分已服"),
    "Missed": ("漏服", "漏服"),
    "Pre-start": ("开始前", "開始前"),
    "Not logged yet": ("尚未记录", "尚未記錄"),
    "%lld logged": ("已记录 %lld 次", "已記錄 %lld 次"),
    "Today · %@": ("今天 · %@", "今天 · %@"),
    "Yesterday · %@": ("昨天 · %@", "昨天 · %@"),
    "Before your schedule started. Tap a circle to log a dose for this day.": (
        "早于计划开始日期。轻点圆圈即可为这一天补录剂量。",
        "早於排程開始日期。點一下圓圈即可為這一天補錄劑量。",
    ),
    "No scheduled meds due on this day.": ("这一天没有计划用药。", "這一天沒有計畫用藥。"),
    "Open Entry": ("打开记录", "開啟記錄"),
    "Options for this logged entry": ("此条记录的选项", "此筆記錄的選項"),
    "Undo": ("撤销", "還原"),
    "%@ · logged at %@": ("%1$@ · 记录于 %2$@", "%1$@ · 記錄於 %2$@"),
    "Logged %@ at %@": ("已于 %2$@ 记录 %1$@", "已於 %2$@ 記錄 %1$@"),
    "Logged %lld doses": ("已记录 %lld 次剂量", "已記錄 %lld 次劑量"),
    "%lld of %lld scheduled doses in %@": (
        "%3$@ 已服 %1$lld / %2$lld 次计划剂量",
        "%3$@ 已服 %1$lld / %2$lld 次排程劑量",
    ),
    "No scheduled doses in %@": ("%@ 没有计划剂量", "%@ 沒有排程劑量"),
    "Opens yesterday in Adherence": ("在依从性中打开昨天", "在依從性中開啟昨天"),
    # 2026-12 localization audit: missing & updated live keys
    '"%@" is already used for a substance. Choose another name for this product.': (
        "“%@”已是某种物质的名称。请为这个制剂另取一个名称。",
        "「%@」已是某種物質的名稱。請為這個製劑另取一個名稱。",
    ),
    '"How is it going?" prompts at set points in a session, each opening a timestamped note. Off by default; turn on per session or for all sessions.': (
        "在场次中的指定时点提示“现在感觉如何？”，每次打开一条带时间戳的笔记。默认关闭，可按单个场次或全部场次开启。",
        "在場次中的指定時點提示「現在感覺如何？」，每次開啟一則帶時間戳的筆記。預設關閉，可依單一場次或全部場次開啟。",
    ),
    "%@ %@ total · est. %lld%% remaining": (
        "总计 %@ %@ · 预计剩余 %lld%%",
        "總計 %@ %@ · 預計剩餘 %lld%%",
    ),
    "%@ %@, plus or minus %@": ("%@ %@，正负 %@", "%@ %@，正負 %@"),
    "%@ ago · ~%@ left": ("%1$@前 · 剩约 %2$@", "%1$@前 · 剩約 %2$@"),
    "%@ is already in Profiles.": ("“%@”已在“个人资料”中。", "「%@」已在「個人檔案」中。"),
    "%@ is on another day. Pick a time on this session's date to keep it within one day.": (
        "%@ 在另一天。请在此场次当天的日期内选择一个时间，使其保持在同一天。",
        "%@ 在另一天。請在此場次當天的日期內選擇一個時間，使其保持在同一天。",
    ),
    "%@ is syncing your journal now.": ("“%@”正在同步你的日记。", "「%@」正在同步你的日記。"),
    "%@ isn't in Profiles yet. Accepting this session also adds them so you can share back.": (
        "“%@”还不在“个人资料”中。接受此场次会同时将其加入，之后你也可以反向共享。",
        "「%@」還不在「個人檔案」中。接受此場次會同時將對方加入，之後你也可以反向分享。",
    ),
    "%@ opened your invite. Nothing is shared until you choose what to share.": (
        "“%@”已打开你的邀请。在你选择要共享的内容之前，不会共享任何数据。",
        "「%@」已開啟你的邀請。在你選擇要分享的內容之前，不會分享任何資料。",
    ),
    "%@ responded, but does not support WebDAV file storage at this address.": (
        "%@ 有响应，但在此地址不支持 WebDAV 文件存储。",
        "%@ 有回應，但在此位址不支援 WebDAV 檔案儲存。",
    ),
    "%@ was previously removed from your devices. On %@, open Settings ▸ Devices & Backup ▸ Your Devices in Piru, tap that device, and choose Remove This Device. Then connect it again with a new code.": (
        "“%@”之前已从你的设备中移除。请在“%@”上打开 Piru 的“设置 ▸ 设备与备份 ▸ 你的设备”，轻点该设备，然后选择“移除此设备”，再用新代码重新连接。",
        "「%@」之前已從你的裝置中移除。請在「%@」上開啟 Piru 的「設定 ▸ 裝置與備份 ▸ 你的裝置」，點一下該裝置，然後選擇「移除此裝置」，再用新代碼重新連線。",
    ),
    "%@: modeled effects end ~%@": ("%@：模型估计效果于约 %@ 结束", "%@：模型估計效果於約 %@ 結束"),
    "%lld percent of %lld classified doses were common or above, %lld heavy": (
        "在 %2$lld 次已分级的剂量中，百分之 %1$lld 为中等或以上，其中 %3$lld 次为大剂量",
        "在 %2$lld 次已分級的劑量中，百分之 %1$lld 為中等或以上，其中 %3$lld 次為大劑量",
    ),
    "%lld ready": ("已选 %lld 项", "已選 %lld 項"),
    "^[%lld dose](inflect: true) ready": ("已选 %lld 份剂量", "已選 %lld 份劑量"),
    "Draw blood midway between injections, or just before the next one for undecanoate.": (
        "在两次注射的中点采血；十一酸酯则在下一次注射前采血。",
        "在兩次注射的中點抽血；十一酸酯則在下一次注射前抽血。",
    ),
    "A model estimate, not a measurement. Estimated body levels do not always match how you feel.": (
        "模型估算，并非实测。估算的体内水平与你的实际感受并不总是一致。",
        "模型估算，並非實測。估算的體內濃度與你的實際感受並不總是一致。",
    ),
    "A new setting removes conditioned tolerance": (
        "陌生环境会消除条件性耐受",
        "陌生環境會消除條件性耐受",
    ),
    "A reminder at each scheduled time. Tapping it opens Quick Log with those meds ready to log.": (
        "在每个计划时间提醒你。轻点提醒会打开快捷记录，并预填该时段的用药以供记录。",
        "在每個排程時間提醒你。點一下提醒會開啟快捷記錄，並預先填好該時段的用藥以便記錄。",
    ),
    "A reminder to rest late in long stimulant sessions.": (
        "在较长的兴奋剂场次后段提醒你休息。",
        "在較長的興奮劑場次後段提醒你休息。",
    ),
    "A second dose soon after the first has a weaker effect because readily releasable neurotransmitter stores are depleted (tachyphylaxis). Those stores replenish within a day.": (
        "首剂后不久再次服用，效果会减弱，因为可即时释放的神经递质储备已耗竭（快速耐受）。这部分储备会在一天内补足。",
        "首劑後不久再次服用，效果會減弱，因為可即時釋放的神經傳導物質儲備已耗竭（快速耐受）。這部分儲備會在一天內補足。",
    ),
    "A summary of how the drug affects the brain's three main signaling chemicals (serotonin, dopamine, and noradrenaline) and whether it releases them or blocks their reuptake. The bar shows the balance between serotonin and dopamine.": (
        "概述药物如何影响大脑三种主要信号化学物质（血清素、多巴胺和去甲肾上腺素），以及它是促进释放还是阻断再摄取。长条显示血清素与多巴胺之间的平衡。",
        "概述藥物如何影響大腦三種主要訊號化學物質（血清素、多巴胺和正腎上腺素），以及它是促進釋放還是阻斷再攝取。長條顯示血清素與多巴胺之間的平衡。",
    ),
    "A visual scale of potency at that target: 3 dots is strong, 1 is weak. Uses the same scale as the Mechanism card.": (
        "该靶点作用强度的直观标尺：3 个点为强，1 个点为弱。与“作用机制”卡片采用同一标准。",
        "該標靶作用強度的直覺標尺：3 個點為強，1 個點為弱。與「作用機制」卡片採用同一標準。",
    ),
    "A warm bath can ease body aches and restlessness, as long as someone is nearby.": (
        "只要有人在附近，泡个热水澡可以缓解身体酸痛和坐立不安。",
        "只要有人在附近，泡個熱水澡可以緩解身體痠痛和坐立不安。",
    ),
    "Accumulation on a repeated schedule": ("重复给药方案下的蓄积", "重複給藥排程下的蓄積"),
    "Acid reducers, antiemetics, laxatives, and gut-motility drugs.": (
        "抑酸药、止吐药、泻药与胃肠动力药。",
        "制酸藥、止吐藥、瀉藥與胃腸蠕動藥。",
    ),
    "Act at the CB1 receptor. Phytocannabinoids are partial agonists with a ceiling effect; synthetic cannabinoids are full agonists without one, which accounts for the difference in risk.": (
        "作用于 CB1 受体。植物大麻素是具有封顶效应的部分激动剂；合成大麻素是没有封顶效应的完全激动剂，这正是两者风险差异的原因。",
        "作用於 CB1 受體。植物大麻素是具有封頂效應的部分促效劑；合成大麻素是沒有封頂效應的完全促效劑，這正是兩者風險差異的原因。",
    ),
    "Active Source": ("当前来源", "目前來源"),
    "Add a blood test to calibrate the curve to your results and narrow the estimate range.": (
        "添加一次血检，将曲线校准到你的实测结果并收窄估算范围。",
        "新增一次抽血檢驗，將曲線校準至你的實測結果並縮小估算範圍。",
    ),
    "Add a note to your session about what you notice right now.": (
        "在场次中记一条笔记，写下此刻注意到的感受。",
        "在場次中新增一則筆記，寫下此刻注意到的感受。",
    ),
    "Add a question": ("添加一个问题", "新增一個問題"),
    "Add Follow-Up": ("添加后续提醒", "新增後續提醒"),
    "Add phase timings to enable a Live Activity timeline like library substances.": (
        "添加各阶段时长，即可像物质库中的物质一样启用实时活动时间轴。",
        "新增各階段時長，即可像物質庫中的物質一樣啟用即時動態時間軸。",
    ),
    "Add tag…": ("添加标签…", "新增標籤…"),
    "Add Time": ("添加时间", "新增時間"),
    "Add Unit": ("添加单位", "新增單位"),
    "Addiction Medicine": ("成瘾医学用药", "成癮醫學用藥"),
    "Adding someone turns on Journal Sync so you can receive what they share.": (
        "添加联系人会开启“日记同步”，以便接收对方共享的内容。",
        "加入聯絡人會開啟「日記同步」，以便接收對方分享的內容。",
    ),
    "Adds a per-dose grapefruit toggle for substances metabolized via CYP3A4, whose breakdown grapefruit slows.": (
        "为经 CYP3A4 代谢、且西柚会减缓其分解的物质添加逐剂西柚开关。",
        "為經 CYP3A4 代謝、且葡萄柚會減緩其分解的物質加入逐劑葡萄柚開關。",
    ),
    "Adds this group’s meds to log": ("将该组用药加入待记录列表", "將該組用藥加入待記錄清單"),
    "ADHD & Wakefulness": ("ADHD 与促醒", "ADHD 與促醒"),
    "Adherence tracks how consistently you take your scheduled meds. Add a med to start tracking.": (
        "依从性追踪你按计划服药的稳定程度。添加一项用药即可开始追踪。",
        "依從性追蹤你按排程服藥的穩定程度。新增一項用藥即可開始追蹤。",
    ),
    "Adjust if your levels run higher or lower than average, or add a blood test instead.": (
        "如果你的水平通常高于或低于平均，可在此调整，或改为添加血检结果。",
        "如果你的濃度通常高於或低於平均，可在此調整，或改為新增抽血檢驗結果。",
    ),
    "Agonists at the 5-HT2A receptor, altering perception, thought, and sense of self. The class divides chemically into phenethylamines, tryptamines, and ergolines (such as LSD).": (
        "5-HT2A 受体的激动剂，会改变知觉、思维与自我感。按化学结构可分为苯乙胺类、色胺类和麦角灵类（如 LSD）。",
        "5-HT2A 受體的促效劑，會改變知覺、思維與自我感。依化學結構可分為苯乙胺類、色胺類和麥角靈類（如 LSD）。",
    ),
    "Agonists at the µ-opioid receptor, producing analgesia, warmth, sedation, and depressed breathing through the same mechanism. Tolerance to analgesia and sedation develops faster than tolerance to depressed breathing, narrowing the safety margin.": (
        "μ-阿片受体的激动剂，通过同一机制产生镇痛、温暖感、镇静和呼吸抑制。对镇痛和镇静的耐受快于对呼吸抑制的耐受，从而收窄安全边际。",
        "μ-鴉片受體的促效劑，透過同一機制產生止痛、溫暖感、鎮靜和呼吸抑制。對止痛和鎮靜的耐受快於對呼吸抑制的耐受，因而收窄安全邊際。",
    ),
    "Alcohol dehydrogenase saturates at about 1 drink, so clearance runs at a fixed rate and each extra drink stacks on the last. Chronic heavy drinking modestly increases clearance (CYP2E1 induction); the ALDH2 “flush” variant slows acetaldehyde clearance.": (
        "乙醇脱氢酶在约 1 标准杯时即饱和，此后以固定速率清除，每多喝一杯都会叠加在上一杯之上。长期大量饮酒会轻度加快清除（CYP2E1 诱导）；ALDH2“脸红”变异则会减慢乙醛清除。",
        "乙醇脫氫酶在約 1 標準杯時即飽和，此後以固定速率清除，每多喝一杯都會疊加在上一杯之上。長期大量飲酒會輕度加快清除（CYP2E1 誘導）；ALDH2「臉紅」變異則會減慢乙醛清除。",
    ),
    "Alert below": ("低于此值提醒", "低於此值提醒"),
    "Alerts you when a tracked item runs low or runs out.": (
        "当你追踪的物品库存偏低或用尽时提醒你。",
        "當你追蹤的項目庫存偏低或用盡時提醒你。",
    ),
    "Alerts you when your 12-hour total for a substance reaches the heavy range listed in its sources.": (
        "当某种物质 12 小时内的总量达到其来源列出的大剂量区间时提醒你。",
        "當某種物質 12 小時內的總量達到其來源列出的大劑量區間時提醒你。",
    ),
    "All substance data is included in the app.": (
        "所有物质数据均内置于 App 中。",
        "所有物質資料均內建於 App 中。",
    ),
    "All substances grouped by class, with generic names.": (
        "按类别分组的全部物质，使用通用名。",
        "依類別分組的全部物質，使用學名。",
    ),
    "All wardrobe items, every color variant, and saved outfits.": (
        "衣橱全部单品、所有配色，以及可保存的造型。",
        "衣櫥全部單品、所有配色，以及可儲存的造型。",
    ),
    "Allergies & Antihistamines": ("过敏与抗组胺药", "過敏與抗組織胺藥"),
    "Alprazolam, lorazepam, buspirone, zolpidem, melatonin.": (
        "阿普唑仑、劳拉西泮、丁螺环酮、唑吡坦、褪黑素。",
        "阿普唑他、勞拉西泮、丁螺環酮、佐沛眠、褪黑激素。",
    ),
    "Already Added": ("已添加", "已加入"),
    "Also available": ("其他可用来源", "其他可用來源"),
    "Anesthetics": ("麻醉药", "麻醉藥"),
    "Antibiotics & Antivirals": ("抗生素与抗病毒药", "抗生素與抗病毒藥"),
    "Anticoagulant": ("抗凝药", "抗凝血藥"),
    "Anticoagulants": ("抗凝药", "抗凝血藥"),
    "ADHD & CNS": ("ADHD 与中枢神经", "ADHD 與中樞神經"),
    "Addiction med": ("成瘾医学用药", "成癮醫學用藥"),
    "Anesthetic": ("麻醉药", "麻醉藥"),
    "Dermatological": ("皮肤药", "皮膚藥"),
    "Muscle Relaxant": ("肌松药", "肌肉鬆弛劑"),
    "Neurological": ("神经系统药", "神經系統藥"),
    "Ophthalmic": ("眼科药", "眼科藥"),
    "Urological": ("泌尿系统药", "泌尿系統藥"),
    "Anticoagulants, antiplatelets, and blood-clotting medicines.": (
        "抗凝药、抗血小板药与凝血相关药物。",
        "抗凝血藥、抗血小板藥與凝血相關藥物。",
    ),
    "Antidepressants": ("抗抑郁药", "抗憂鬱藥"),
    "Antiepileptics, gabapentinoids, and mood stabilizers.": (
        "抗癫痫药、加巴喷丁类与心境稳定剂。",
        "抗癲癇藥、加巴噴丁類與情緒穩定劑。",
    ),
    "Antipsychotics": ("抗精神病药", "抗精神病藥"),
    "Anxiety & Sleep": ("焦虑与睡眠", "焦慮與睡眠"),
    "Any of these?": ("有下面这些吗？", "有下面這些嗎？"),
    "Any word generates its own pattern, and the same word always generates the same one.": (
        "任意词语都会生成专属图案，同一个词始终生成相同的图案。",
        "任意詞語都會產生專屬圖案，同一個詞一律產生相同的圖案。",
    ),
    "Anyone with access to the backup can read your journal.": (
        "任何能访问这份备份的人都可以读取你的日记。",
        "任何能存取這份備份的人都可以讀取你的日記。",
    ),
    "Apixaban, clopidogrel, heparin, rivaroxaban.": (
        "阿哌沙班、氯吡格雷、肝素、利伐沙班。",
        "阿哌沙班、氯吡格雷、肝素、利伐沙班。",
    ),
    "Appearance": ("外观", "外觀"),
    "Appointment with": ("就诊对象", "就診對象"),
    "Approved medicines and supplements with local brand names first; hides recreational and research compounds from browsing and search.": (
        "获批药物与补充剂，优先显示本地商品名；在浏览和搜索中隐藏娱乐性与研究用化合物。",
        "核准藥物與補充劑，優先顯示本地商品名；在瀏覽和搜尋中隱藏娛樂性與研究用化合物。",
    ),
    "Approved medicines and supplements, local brand names first. Hides recreational and research compounds from browsing and search.": (
        "获批药物与补充剂，优先显示本地商品名。在浏览和搜索中隐藏娱乐性与研究用化合物。",
        "核准藥物與補充劑，優先顯示本地商品名。在瀏覽和搜尋中隱藏娛樂性與研究用化合物。",
    ),
    "As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Feeling below baseline before recovering overnight; deeper dips shift toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.": (
        "当多巴胺降到适应设定点以下时，急性适应与残余清醒感可能将感受拉至基线以下，随后在夜间恢复；跌落越深，曲线越偏向红色。阴影带表示人体清除率与敏感度差异下的典型 80% 区间。",
        "當多巴胺降到適應設定點以下時，急性適應與殘餘清醒感可能將感受拉至基線以下，隨後在夜間恢復；跌落越深，曲線越偏向紅色。陰影帶表示人體清除率與敏感度差異下的典型 80% 區間。",
    ),
    "Asthma, Cough & Cold": ("哮喘、止咳与感冒", "氣喘、止咳與感冒"),
    "ATC code": ("ATC 编码", "ATC 代碼"),
    "Auto-checked when you log a dose with the same substance and route.": (
        "记录相同物质和给药途径的剂量时自动勾选。",
        "記錄相同物質和給藥途徑的劑量時自動勾選。",
    ),
    "Avoid greasy, heavy food; it often makes nausea worse.": (
        "避免油腻、厚重的食物；它们常会加重恶心。",
        "避免油膩、厚重的食物；它們常會加重噁心。",
    ),
    "Avoid intense or crowded environments until you feel steady.": (
        "在感觉平稳之前，避开嘈杂或拥挤的环境。",
        "在感覺平穩之前，避開嘈雜或擁擠的環境。",
    ),
    "Avoid mixing alcohol with metronidazole or certain other antibiotics. They block this same step and can cause a severe reaction even after a small drink.": (
        "避免将酒精与甲硝唑或某些其他抗生素同用。它们会阻断同一步骤，即使少量饮酒也可能引发严重反应。",
        "避免將酒精與甲硝唑或某些其他抗生素併用。它們會阻斷同一步驟，即使少量飲酒也可能引發嚴重反應。",
    ),
    "Avoid screens and stressful feeds while you are still unusually sensitive.": (
        "在感官依然格外敏感的时候，避开屏幕和令人紧绷的信息流。",
        "在感官依然格外敏感的時候，避開螢幕和令人緊繃的動態訊息。",
    ),
    "Background stars, hearts, and stickers. Off automatically with Reduce Motion.": (
        "背景中的星星、爱心和贴纸。开启“减弱动态效果”时自动关闭。",
        "背景中的星星、愛心和貼紙。開啟「減少動態效果」時自動關閉。",
    ),
    "Backgrounds & App Icons": ("背景与 App 图标", "背景與 App 圖示"),
    "Backing up here replaces the existing backup. Merge first to keep entries that are only in the backup.": (
        "备份到这里会替换已有备份。请先合并，以保留仅存在于备份中的记录。",
        "備份到這裡會取代現有備份。請先合併，以保留僅存在於備份中的記錄。",
    ),
    "Backing up here replaces the existing backup. Merge first to keep entries that are only in the backup. If another device backs up here, use a separate folder or account for this device.": (
        "备份到这里会替换已有备份。请先合并，以保留仅存在于备份中的记录。如果有另一台设备也备份到这里，请为本设备使用单独的文件夹或账户。",
        "備份到這裡會取代現有備份。請先合併，以保留僅存在於備份中的記錄。如果有另一部裝置也備份到這裡，請為本裝置使用單獨的資料夾或帳號。",
    ),
    "Backups and settings": ("备份与设置", "備份與設定"),
    "Backups, export, and import are under Tools ▸ Devices & Backup; preferences are under Settings.": (
        "备份、导出与导入在“工具 ▸ 设备与备份”；偏好设置在“设置”。",
        "備份、匯出與匯入在「工具 ▸ 裝置與備份」；偏好設定在「設定」。",
    ),
    "Barcodes are matched offline against built-in US and French registries. Other products are matched by name.": (
        "条码会离线匹配内置的美国和法国药品登记数据，其他制剂按名称匹配。",
        "條碼會離線比對內建的美國和法國藥品登記資料，其他製劑依名稱比對。",
    ),
    "Barely builds tolerance; stopping suddenly can cause a sharp blood pressure rebound.": (
        "几乎不产生耐受；突然停用可能导致血压剧烈反弹。",
        "幾乎不產生耐受；突然停用可能導致血壓劇烈反彈。",
    ),
    "Benzodiazepines ≈ %@ mg diazepam eq./day": (
        "苯二氮䓬类 ≈ %@ mg 地西泮当量/天",
        "苯二氮平類 ≈ %@ mg 地西泮當量/天",
    ),
    "Bladder, prostate, and erectile-dysfunction therapies.": (
        "膀胱、前列腺及勃起功能障碍用药。",
        "膀胱、攝護腺及勃起功能障礙用藥。",
    ),
    "Block histamine H1 receptors. First-generation antihistamines cross into the brain and are strongly anticholinergic, causing sedation and, at high doses, delirium.": (
        "阻断组胺 H1 受体。第一代抗组胺药可进入大脑并具强抗胆碱作用，会引起镇静，高剂量下可致谵妄。",
        "阻斷組織胺 H1 受體。第一代抗組織胺藥可進入大腦並具強抗膽鹼作用，會引起鎮靜，高劑量下可致譫妄。",
    ),
    "Block the NMDA glutamate receptor, detaching perception from bodily sensation. Effects scale sharply with dose, from analgesia to anesthesia.": (
        "阻断 NMDA 谷氨酸受体，使知觉与身体感觉分离。效应随剂量急剧增强，从镇痛直至麻醉。",
        "阻斷 NMDA 麩胺酸受體，使知覺與身體感覺分離。效應隨劑量急劇增強，從止痛直至麻醉。",
    ),
    "Block the orexin receptors that maintain wakefulness rather than enhancing GABA. They add next-day sedation with other depressants, without brainstem respiratory depression.": (
        "阻断维持清醒的食欲素受体，而非增强 GABA。与其他抑制剂合用会加重次日镇静，但不会引起脑干性呼吸抑制。",
        "阻斷維持清醒的食慾素受體，而非增強 GABA。與其他抑制劑併用會加重隔日鎮靜，但不會引起腦幹性呼吸抑制。",
    ),
    "Blocks background access to journal files while iPad is locked. Widgets stay hidden, and Apple Watch doses sync after you unlock.": (
        "iPad 锁定时阻止后台访问日记文件。小组件保持隐藏，Apple Watch 记录的剂量会在解锁后同步。",
        "iPad 鎖定時阻止背景存取日記檔案。小工具保持隱藏，Apple Watch 記錄的劑量會在解鎖後同步。",
    ),
    "Blocks background access to journal files while iPhone is locked. Widgets stay hidden, and Apple Watch doses sync after you unlock.": (
        "iPhone 锁定时阻止后台访问日记文件。小组件保持隐藏，Apple Watch 记录的剂量会在解锁后同步。",
        "iPhone 鎖定時阻止背景存取日記檔案。小工具保持隱藏，Apple Watch 記錄的劑量會在解鎖後同步。",
    ),
    "Blocks serotonin and noradrenaline reuptake like an SNRI, plus histamine, muscarinic, and α₁ receptors. That extra binding causes the sedation, dry mouth, and narrow safety margin in overdose.": (
        "像 SNRI 一样阻断血清素和去甲肾上腺素再摄取，同时还结合组胺、毒蕈碱和 α₁ 受体。这些额外结合导致镇静、口干，以及过量时安全边际狭窄。",
        "像 SNRI 一樣阻斷血清素和正腎上腺素再攝取，同時還結合組織胺、蕈毒鹼和 α₁ 受體。這些額外結合導致鎮靜、口乾，以及過量時安全邊際狹窄。",
    ),
    "Blocks serotonin reuptake and acts directly on several serotonin receptors (agonist at some, antagonist at others). That direct receptor activity is what distinguishes it from an SSRI.": (
        "阻断血清素再摄取，并直接作用于多种血清素受体（对部分为激动，对部分为拮抗）。这种直接的受体活性正是它区别于 SSRI 之处。",
        "阻斷血清素再攝取，並直接作用於多種血清素受體（對部分為促效，對部分為拮抗）。這種直接的受體活性正是它區別於 SSRI 之處。",
    ),
    "Blocks the enzyme that breaks down monoamines instead of the transporters that recycle them, raising serotonin, noradrenaline, and dopamine together. The tyramine restriction and long interaction list follow from that.": (
        "阻断分解单胺的酶而非回收单胺的转运体，使血清素、去甲肾上腺素和多巴胺同时升高。酪胺饮食限制与广泛的相互作用列表都源于此。",
        "阻斷分解單胺的酵素而非回收單胺的轉運體，使血清素、正腎上腺素和多巴胺同時升高。酪胺飲食限制與廣泛的交互作用清單都源於此。",
    ),
    "Blocks the noradrenaline transporter while sparing serotonin and dopamine transporters. In the prefrontal cortex, that same transporter also clears dopamine, so the effect there is not as purely noradrenergic as the name suggests.": (
        "阻断去甲肾上腺素转运体，不影响血清素和多巴胺转运体。在前额叶皮层，该转运体同时也清除多巴胺，因此局部效应并不像名称暗示的那样单纯偏向去甲肾上腺素。",
        "阻斷正腎上腺素轉運體，不影響血清素和多巴胺轉運體。在前額葉皮質，該轉運體同時也清除多巴胺，因此局部效應並不像名稱暗示的那樣單純偏向正腎上腺素。",
    ),
    "Blood alcohol estimates use an average weight of %@ until you add yours.": (
        "在你添加体重之前，血液酒精浓度估算将按平均体重 %@ 计算。",
        "在你新增體重之前，血液酒精濃度估算將依平均體重 %@ 計算。",
    ),
    "Blood level (multiples of peak after %@)": (
        "血药浓度（%@ 后峰值的倍数）",
        "血中濃度（%@ 後峰值的倍數）",
    ),
    "Blood pressure, beta-blockers, statins, heart rhythm.": (
        "血压药、β 受体阻滞剂、他汀类、心律药。",
        "血壓藥、β 受體阻斷劑、史他汀類、心律藥。",
    ),
    "Blood pressure, heart rhythm, angina, and cholesterol therapies.": (
        "血压、心律、心绞痛与降脂用药。",
        "血壓、心律、心絞痛與降血脂用藥。",
    ),
    "Brain & Nerves": ("大脑与神经", "大腦與神經"),
    "Brand or generic name": ("商品名或通用名", "商品名或學名"),
    "Breathing & Allergy": ("呼吸与过敏", "呼吸與過敏"),
    "Builds quickly and recovers fairly quickly once you stop.": (
        "形成得快，停用后恢复得也相当快。",
        "形成得快，停用後恢復得也相當快。",
    ),
    "Can't tell if this separator marks decimals or thousands. Retype the amount.": (
        "无法判断此分隔符表示小数点还是千位分隔符。请重新输入剂量。",
        "無法判斷此分隔符號代表小數點還是千位分隔符號。請重新輸入劑量。",
    ),
    "Cetirizine, a common non-drowsy antihistamine, is hydroxyzine's main metabolite. Because it is far less sedating, hydroxyzine's calming effect fades into standard antihistamine activity as it converts.": (
        "西替利嗪是一种常见的非嗜睡抗组胺药，也是羟嗪的主要代谢物。由于其镇静作用弱得多，随着转化进行，羟嗪的镇静效果会逐渐转为常规抗组胺作用。",
        "西替利嗪是一種常見的非嗜睡抗組織胺藥，也是羥嗪的主要代謝物。由於其鎮靜作用弱得多，隨著轉化進行，羥嗪的鎮靜效果會逐漸轉為一般抗組織胺作用。",
    ),
    "Cetirizine, loratadine, diphenhydramine, fexofenadine.": (
        "西替利嗪、氯雷他定、苯海拉明、非索非那定。",
        "西替利嗪、氯雷他定、苯海拉明、非索非那定。",
    ),
    "Changing On hand logs a correction. Setting Full supply, Single dose, or Alert below to 0 disables it.": (
        "修改“现有量”会记为一次校正。将“满量”、“单次剂量”或“低于此值提醒”设为 0 即可关闭该项。",
        "修改「現有量」會記為一次校正。將「滿量」、「單次劑量」或「低於此值提醒」設為 0 即可關閉該項。",
    ),
    "Check in during this session?": (
        "要在本场次中接收状态确认吗？",
        "要在本場次中接收狀態確認嗎？",
    ),
    "Check that %@ shows these three words. It receives your journal and can edit it.": (
        "请确认“%@”显示这三个词。它会接收你的日记，并且可以编辑。",
        "請確認「%@」顯示這三個詞。它會接收你的日記，並且可以編輯。",
    ),
    "Check-in mood and energy by hours elapsed": (
        "状态确认中的心情与精力，按已过小时数",
        "狀態確認中的心情與精力，依已經過小時數",
    ),
    "Check-ins start when you log a dose with duration data, and shift if you log another dose. Edit or stop them from the session menu.": (
        "记录带有持续时间数据的剂量后，状态确认会自动开始；再记录新剂量时时间会随之顺延。可在场次菜单中编辑或停止。",
        "記錄帶有持續時間資料的劑量後，狀態確認會自動開始；再記錄新劑量時時間會隨之順延。可在場次選單中編輯或停止。",
    ),
    "Check-ins, session alerts, and follow-ups stay silent during quiet hours. Scheduled reminders and safety warnings still come through.": (
        "勿扰时段内，状态确认、场次提醒和后续提醒会保持静音。定时提醒和安全警告仍会送达。",
        "勿擾時段內，狀態確認、場次提醒和後續提醒會保持靜音。排程提醒和安全警告仍會送達。",
    ),
    "Choose a focus duration.": ("选择专注时长。", "選擇專注時長。"),
    "Choose a library": ("选择物质库模式", "選擇物質庫模式"),
    "Classification for this substance is debated; the conventional label is shown.": (
        "该物质的归类尚有争议，此处显示的是惯用分类。",
        "該物質的歸類尚有爭議，此處顯示的是慣用分類。",
    ),
    "Club isn’t open yet. All Club features are unlocked until it opens.": (
        "Club 尚未开放。在开放之前，所有 Club 功能均已解锁。",
        "Club 尚未開放。在開放之前，所有 Club 功能均已解鎖。",
    ),
    'Cocaethylene adds extra strain on the heart and liver beyond cocaine alone. The widely repeated "18–25× sudden death" figure is not supported by evidence, but the added cardiac and liver strain is real.': (
        "可卡乙烯对心脏和肝脏的负担高于单用可卡因。广为流传的“猝死风险 18–25 倍”缺乏证据支持，但额外的心脏与肝脏负担是真实的。",
        "古柯乙烯對心臟和肝臟的負擔高於單用古柯鹼。廣為流傳的「猝死風險 18–25 倍」缺乏證據支持，但額外的心臟與肝臟負擔是真實的。",
    ),
    "Collapses this section": ("收起此分区", "收合此區塊"),
    "Combining methylphenidate and alcohol adds cardiovascular strain beyond either substance alone, and because ethylphenidate lasts longer than methylphenidate, that load on the heart persists longer.": (
        "哌甲酯与酒精同用对心血管的负担超过单用任一者；由于乙苯哌酯比哌甲酯更持久，这种心脏负荷也会持续更长时间。",
        "派醋甲酯與酒精併用對心血管的負擔超過單用任一者；由於乙苯哌酯比派醋甲酯更持久，這種心臟負荷也會持續更長時間。",
    ),
    "Common in the UK": ("英国常见药", "英國常見藥"),
    "Commonly reported as effects wear off. Note when it started.": (
        "药效消退时常见。记下它是什么时候开始的。",
        "藥效消退時常見。記下它是什麼時候開始的。",
    ),
    "Commonly reported with this class. Even a small snack or drink can help.": (
        "这一类常见。即使少量进食或喝点东西也有帮助。",
        "這一類常見。即使少量進食或喝點東西也有幫助。",
    ),
    "Commonly reported with this class. Some people find light movement easier than sitting still.": (
        "这一类常见。有些人会觉得轻度活动比静坐更舒服。",
        "這一類常見。有些人會覺得輕度活動比靜坐更舒服。",
    ),
    "Compare %lld sources": ("对比 %lld 个来源", "比較 %lld 個來源"),
    "Compare weeks, months, or the period since your last appointment, and export a one-page summary.": (
        "对比数周、数月或上次就诊以来的变化，并导出一页摘要。",
        "比較數週、數月或上次就診以來的變化，並匯出一頁摘要。",
    ),
    "Computed physicochemical descriptors (PubChem, NPS-DataHub).": (
        "计算得出的理化性质参数（PubChem、NPS-DataHub）。",
        "計算得出的理化性質參數（PubChem、NPS-DataHub）。",
    ),
    "Controlled": ("管制物质", "管制物質"),
    "Couldn't access Keychain.": ("无法访问钥匙串。", "無法存取鑰匙圈。"),
    "Couldn't open this screen:": ("无法打开此页面：", "無法開啟此頁面："),
    "Couldn't process the passphrase.": ("无法处理口令。", "無法處理通行碼。"),
    "Counted in %@. Doses logged in mg are deducted using this strength.": (
        "以 %@ 计数。以 mg 记录的剂量会按此规格扣除。",
        "以 %@ 計數。以 mg 記錄的劑量會依此規格扣除。",
    ),
    "Counts of your own ratings. A difference between two periods doesn’t show what caused it.": (
        "这些只是对你自己评分的统计。两个时段之间的差异不能说明原因。",
        "這些只是對你自己評分的統計。兩個時段之間的差異不能說明原因。",
    ),
    "Created when you export and saved where you choose. Exports are unencrypted unless you choose an encrypted backup.": (
        "在你导出时生成，并保存到你选择的位置。除非选择加密备份，否则导出文件不加密。",
        "在你匯出時產生，並儲存到你選擇的位置。除非選擇加密備份，否則匯出檔案不加密。",
    ),
    "Creates a backup of your journal encrypted with the same key as your iCloud backup, for a shortcut to save anywhere.": (
        "使用与 iCloud 备份相同的密钥创建日记加密备份，供快捷指令保存到任意位置。",
        "使用與 iCloud 備份相同的金鑰建立日記加密備份，供捷徑儲存到任意位置。",
    ),
    "Crisis & Emergency Lines": ("危机与急救热线", "危機與急救熱線"),
    "Crisis & Emergency Lines: %@": ("危机与急救热线：%@", "危機與急救熱線：%@"),
    "Cross-tolerance follows shared receptors": (
        "交叉耐受取决于共同受体",
        "交叉耐受取決於共同受體",
    ),
    "Cumulative dose warnings use your logged entries and reference ranges. Coverage is incomplete.": (
        "累积剂量警告基于你记录的内容和参考范围。覆盖并不完整。",
        "累積劑量警告基於你記錄的內容和參考範圍。涵蓋並不完整。",
    ),
    "Current Skin": ("当前皮肤", "目前皮膚"),
    "Custom and personalized substances appear here. You can also create them from Quick Log search.": (
        "自定义和个性化的物质会显示在这里。你也可以在快捷记录搜索中创建它们。",
        "自訂和個人化的物質會顯示在這裡。你也可以在快捷記錄搜尋中建立它們。",
    ),
    "Custom Half-Life": ("自定义半衰期", "自訂半衰期"),
    "Custom products you created, ready to add to My Meds.": (
        "你创建的自定义制剂，可直接添加到“我的用药”。",
        "你建立的自訂製劑，可直接加入「我的用藥」。",
    ),
    "Cyclobenzaprine, methocarbamol, tizanidine, baclofen.": (
        "环苯扎林、美索巴莫、替扎尼定、巴氯芬。",
        "環苯扎林、美索巴莫、替扎尼定、巴氯芬。",
    ),
    "Daily check-ins and Piru’s wardrobe": ("每日记录与 Piru 的衣橱", "每日記錄與 Piru 的衣櫥"),
    "Daily ratings (1–5)": ("每日评分（1–5）", "每日評分（1–5）"),
    "Database Size": ("数据库大小", "資料庫大小"),
    "Define conversions like 1 capsule = 30 mg for a substance's dose picker (0.5 capsule logs as 15 mg).": (
        "为某种物质的剂量选择器定义换算关系，例如“1 粒 = 30 mg”（记录 0.5 粒即记为 15 mg）。",
        "為某種物質的劑量選擇器定義換算關係，例如「1 粒 = 30 mg」（記錄 0.5 粒即記為 15 mg）。",
    ),
    "Deleting this profile also deletes %@'s journal, including every dose, session, note, and medication logged for them.": (
        "删除此个人资料会同时删除%@的日记，包括为其记录的所有剂量、场次、笔记和用药。",
        "刪除此個人檔案會同時刪除%@的日記，包括為其記錄的所有劑量、場次、筆記和用藥。",
    ),
    "Detailed": ("详细", "詳細"),
    "Device backups exclude all Piru data.": (
        "设备备份不包含任何 Piru 数据。",
        "裝置備份不包含任何 Piru 資料。",
    ),
    "Dextrorphan blocks NMDA receptors more strongly than DXM itself. As the more dissociative compound, it is the main reason effects change in quality at higher doses beyond lasting longer.": (
        "右啡烷对 NMDA 受体的阻断作用强于右美沙芬本身。作为解离性更强的化合物，它是高剂量时效应性质发生改变（而不只是持续更久）的主要原因。",
        "右啡烷對 NMDA 受體的阻斷作用強於右美沙芬本身。作為解離性更強的化合物，它是高劑量時效應性質發生改變（而不只是持續更久）的主要原因。",
    ),
    "Diabetes, thyroid, corticosteroid, and hormone therapies.": (
        "糖尿病、甲状腺、皮质类固醇与激素用药。",
        "糖尿病、甲狀腺、皮質類固醇與荷爾蒙用藥。",
    ),
    "Did It Work?": ("起效了吗？", "起效了嗎？"),
    "Do not drive or operate machinery. Feeling normal does not mean you can drive safely.": (
        "不要开车或操作机械。感觉正常并不代表你可以安全驾驶。",
        "不要開車或操作機械。感覺正常並不代表你可以安全駕駛。",
    ),
    "Do not drive. Feeling less sedated does not mean memory or coordination are unimpaired.": (
        "不要开车。感觉没那么困，并不代表记忆力或协调性没有受损。",
        "不要開車。感覺沒那麼睏，並不代表記憶力或協調性沒有受損。",
    ),
    "Do not drive. Feeling normal does not mean you can drive safely.": (
        "不要开车。感觉正常并不代表你可以安全驾驶。",
        "不要開車。感覺正常並不代表你可以安全駕駛。",
    ),
    "Don't use alone and don't mix with other depressants. An overdose causes sudden loss of consciousness with no warning. You can't give yourself naloxone, so someone with you needs it and should call emergency services.": (
        "不要独自使用，也不要与其他抑制剂混用。过量会毫无预兆地导致突然失去意识。你无法给自己使用纳洛酮，因此身边的人需要备有纳洛酮并呼叫急救。",
        "不要獨自使用，也不要與其他抑制劑混用。過量會毫無預兆地導致突然失去意識。你無法給自己使用納洛酮，因此身邊的人需要備有納洛酮並呼叫急救。",
    ),
    "Dopamine–serotonin balance": ("多巴胺–血清素平衡", "多巴胺–血清素平衡"),
    "Dose ranges stay the same as the base substance. Only the duration curve changes.": (
        "剂量范围与基础物质保持一致，仅持续时间曲线有所不同。",
        "劑量範圍與基礎物質保持一致，僅持續時間曲線有所不同。",
    ),
    "Dose: %@ %@": ("剂量：%@ %@", "劑量：%@ %@"),
    "Doses are milligrams of THC. Flower needed ≈ desired THC ÷ the strain's %THC (e.g., 3 mg ÷ 18% ≈ 0.02 g). Smoking loses 50–80% to combustion, so actual flower amounts are higher.": (
        "剂量为 THC 的毫克数。所需花量 ≈ 目标 THC ÷ 品种的 THC 百分比（例如 3 mg ÷ 18% ≈ 0.02 g）。吸食会因燃烧损失 50–80%，因此实际所需花量更高。",
        "劑量為 THC 的毫克數。所需花量 ≈ 目標 THC ÷ 品種的 THC 百分比（例如 3 mg ÷ 18% ≈ 0.02 g）。吸食會因燃燒損失 50–80%，因此實際所需花量更高。",
    ),
    "Doses of the chosen form are deducted from this item. An item set to Any covers all other forms.": (
        "所选形态的剂量会从此项目扣除。设为“任意”的项目涵盖其余所有形态。",
        "所選形態的劑量會從此項目扣除。設為「任意」的項目涵蓋其餘所有形態。",
    ),
    "Doses per day and the time between them": (
        "每日剂量次数及各次之间的间隔",
        "每日劑量次數及各次之間的間隔",
    ),
    "Doses taken together become one shared session per person. A person set to Skip is not imported.": (
        "一起服用的剂量会在每个人的日记中各生成一个共享场次。设为“跳过”的人不会导入。",
        "一起服用的劑量會在每個人的日記中各產生一個共享場次。設為「跳過」的人不會匯入。",
    ),
    "Drag to pan, pinch to zoom, and press and hold to inspect a point.": (
        "拖动平移，双指捏合缩放，长按查看某一点的数据。",
        "拖曳平移，雙指捏合縮放，按住不放以檢視某一點的資料。",
    ),
    "Drag to set the order of class sections. Use Reset to restore the current sort order.": (
        "拖动以调整类别分区的顺序。使用“重置”可恢复为当前排序方式。",
        "拖移以調整類別區塊的順序。使用「重設」可還原為目前的排序方式。",
    ),
    "Drink some water.": ("记得喝点水。", "記得喝點水。"),
    "Drink some water. Stimulants can mask thirst.": (
        "记得喝点水。兴奋剂可能会掩盖口渴感。",
        "記得喝點水。興奮劑可能會掩蓋口渴感。",
    ),
    "Eat something even without hunger, such as protein and complex carbohydrates.": (
        "即使不饿也吃点东西，例如蛋白质和复合碳水化合物。",
        "即使不餓也吃點東西，例如蛋白質和複合碳水化合物。",
    ),
    "Eat something simple: warm food, fruit, or whatever appeals to you.": (
        "吃点简单的东西：温热的食物、水果，或任何你吃得下的。",
        "吃點簡單的東西：溫熱的食物、水果，或任何你吃得下的。",
    ),
    "Edibles also take effect slowly, usually in 30 minutes to 2 hours, and last much longer, often 6–10 hours. Taking more before the first dose takes effect can combine into a much stronger, longer experience than intended.": (
        "食用型起效也较慢，通常需要 30 分钟到 2 小时，且持续时间长得多，常达 6–10 小时。在第一剂起效前补服，叠加后的体验可能会比预期强得多、久得多。",
        "食用型起效也較慢，通常需要 30 分鐘到 2 小時，且持續時間長得多，常達 6–10 小時。在第一劑起效前補服，疊加後的體驗可能會比預期強得多、久得多。",
    ),
    "Educational reference based on first-pass metabolism of oral THC. Onset and duration vary with dose, product, and tolerance.": (
        "基于口服 THC 首过代谢的科普参考。起效与持续时间会因剂量、制剂和耐受性而异。",
        "基於口服 THC 首渡代謝的知識參考。起效與持續時間會因劑量、製劑和耐受性而異。",
    ),
    "Educational reference based on your self-reported alcohol flush.": (
        "基于你自报喝酒脸红情况的参考说明。",
        "基於你自報喝酒臉紅情況的參考說明。",
    ),
    "Effects feel strongest while dopamine is rising. 2 hours after the peak, dopamine is down %@ while Feeling is down %@.": (
        "多巴胺上升阶段效果感觉最强。峰值后 2 小时，多巴胺下降了 %@，而感受已下降了 %@。",
        "多巴胺上升階段效果感覺最強。峰值後 2 小時，多巴胺下降了 %@，而感受已下降了 %@。",
    ),
    "Elapsed": ("已过", "已過"),
    "Energy and focus adapt more slowly, declining steadily and outlasting Feeling.": (
        "精力与专注的适应较慢，会平稳回落，且比感受持续更久。",
        "精力與專注的適應較慢，會平穩回落，且比感受持續更久。",
    ),
    "Enter the 64-character backup key shown under Show Backup Key on the device that created this backup.": (
        "请输入创建此备份的设备在“显示备份密钥”下显示的 64 位备份密钥。",
        "請輸入建立此備份的裝置在「顯示備份金鑰」下顯示的 64 個字元備份金鑰。",
    ),
    "Enter the vial's concentration. A volume alone isn't a dose.": (
        "请输入药瓶浓度。仅有体积不构成剂量。",
        "請輸入藥瓶濃度。僅有體積不構成劑量。",
    ),
    "Entries before this hour count toward the previous day. Set to midnight for standard calendar days.": (
        "此时间之前的记录计入前一天。设为午夜即按标准日历日计算。",
        "此時間之前的記錄計入前一天。設為午夜即依標準日曆日計算。",
    ),
    "Entries from your other devices are syncing. To undo, open Your Devices.": (
        "你其他设备上的记录正在同步过来。如需撤销，请打开“你的设备”。",
        "你其他裝置上的記錄正在同步過來。如要還原，請開啟「你的裝置」。",
    ),
    "Estimated Active": ("估算仍活跃", "估算仍活躍"),
    "Estimated active levels in your body over time": (
        "估算体内活性水平随时间的变化",
        "估算體內活性濃度隨時間的變化",
    ),
    "Estimated adaptation by receptor pathway": (
        "按受体通路估算的适应程度",
        "依受體路徑估算的適應程度",
    ),
    "Estimated from your average daily use over the last 7 days. Shown only when you have logged doses on most days, so a single entry does not skew the estimate.": (
        "根据你过去 7 天的日均用量估算。仅在多数日子都有记录时显示，避免单次记录导致估算失真。",
        "根據你過去 7 天的日均用量估算。僅在多數日子都有記錄時顯示，避免單筆記錄導致估算失真。",
    ),
    "Estimated onset and offset times come from this med's duration data, using the same model as the timeline.": (
        "估算的起效与消退时间来自该用药的持续时间数据，与时间轴采用同一模型。",
        "估算的起效與消退時間來自該用藥的持續時間資料，與時間軸採用同一模型。",
    ),
    "Estimated onset ~%@ · offset ~%@": ("预计起效 ~%@ · 消退 ~%@", "預計起效 ~%@ · 消退 ~%@"),
    "Every layer above is calculated from your dose log and elapsed time. Much of actual tolerance is associative: it attaches to the setting, routines, and cues around a dose. That is why tolerance in a familiar context can be much higher than in an unfamiliar one, and why those cues without the dose can produce the opposite of the drug's effect. Piru does not record where you were or what you were doing, so treat this estimate as pharmacological only, not total tolerance.": (
        "以上各层均根据你的剂量记录和经过时间计算。真实耐受中有很大一部分属于联结性耐受，与用药时的环境、习惯和线索绑定。这就是为什么熟悉情境下的耐受可能远高于陌生环境，也是为什么仅出现这些线索而未用药时，身体会产生与药效相反的反应。Piru 不记录你身处何地或正在做什么，因此请仅将此估算视为药理学耐受，而非总耐受。",
        "以上各層均根據你的劑量記錄和經過時間計算。真實耐受中有很大一部分屬於聯結性耐受，與用藥時的環境、習慣和線索綁定。這就是為什麼熟悉情境下的耐受可能遠高於陌生環境，也是為什麼僅出現這些線索而未用藥時，身體會產生與藥效相反的反應。Piru 不記錄你身處何地或正在做什麼，因此請僅將此估算視為藥理學耐受，而非總耐受。",
    ),
    "Every section your journal has data for": ("日记中有数据的所有板块", "日記中有資料的所有區塊"),
    "Every skin supports light and dark modes. Follow System matches your device setting.": (
        "每款皮肤均支持浅色和深色模式。“跟随系统”会匹配你的设备设置。",
        "每款皮膚均支援淺色和深色模式。「跟隨系統」會符合你的裝置設定。",
    ),
    "Every source recorded in the included substance database.": (
        "内置物质数据库中收录的所有来源。",
        "內建物質資料庫中收錄的所有來源。",
    ),
    "Every substance grouped by class, using generic names. Includes medicines, supplements, and all other substances.": (
        "按类别分组展示全部物质，使用通用名。包含药物、补充剂及其他所有物质。",
        "依類別分組顯示全部物質，使用學名。包含藥物、補充劑及其他所有物質。",
    ),
    "Everyone puts all profiles' doses in one file, labeled by each profile's name.": (
        "“所有人”会将全部个人资料的剂量放进同一个文件，并标注各自的名称。",
        "「所有人」會將全部個人檔案的劑量放進同一個檔案，並標註各自的名稱。",
    ),
    "Everyone puts all profiles' journals in one file. Importing it restores each as its own profile.": (
        "“所有人”会将全部个人资料的日记放进同一个文件。导入时会各自恢复为独立的个人资料。",
        "「所有人」會將全部個人檔案的日記放進同一個檔案。匯入時會各自還原為獨立的個人檔案。",
    ),
    "Evidence and caveats": ("证据与注意事项", "證據與注意事項"),
    "Excludes Peptides, Mind & Cognition, Pharmaceuticals, and Miscellaneous entries from the Journal.": (
        "不在日记中显示肽类、精神与认知、药品及杂项记录。",
        "不在日記中顯示胜肽、精神與認知、藥品及雜項記錄。",
    ),
    "Excludes supplements and Quiet Med doses from the Journal.": (
        "不在日记中显示补充剂和静默用药的剂量。",
        "不在日記中顯示補充劑和靜默用藥的劑量。",
    ),
    "Expands this section": ("展开此分区", "展開此區塊"),
    "Eye & Ear": ("眼耳用药", "眼耳用藥"),
    "Familiar music can help ground you, especially during a psychedelic experience.": (
        "熟悉的音乐有助于让你稳定下来，尤其在迷幻体验期间。",
        "熟悉的音樂有助於讓你穩定下來，尤其在迷幻體驗期間。",
    ),
    "Feeling detached or unfamiliar with your surroundings for a while is commonly reported.": (
        "一段时间内感到抽离或对周围环境陌生，是常见报告。",
        "一段時間內感到抽離或對周圍環境陌生，是常見報告。",
    ),
    "Find notes, check-ins, and session splitting in this menu.": (
        "在此菜单中可找到笔记、状态确认和拆分场次。",
        "在此選單中可找到筆記、狀態確認和拆分場次。",
    ),
    "First choose whether to merge this device's journal with the one on your Apple Account.": (
        "请先选择是否将本设备的日记与你 Apple 账户中的日记合并。",
        "請先選擇是否將本裝置的日記與你 Apple 帳號中的日記合併。",
    ),
    "First- and second-generation antipsychotics and mood stabilizers.": (
        "第一代、第二代抗精神病药与心境稳定剂。",
        "第一代、第二代抗精神病藥與情緒穩定劑。",
    ),
    "Focus session complete.": ("专注时段已结束。", "專注時段已結束。"),
    "Follow-Up": ("后续提醒", "後續提醒"),
    "Follow-up %lld": ("第 %lld 次后续提醒", "第 %lld 次後續提醒"),
    "For most drugs, effects develop tolerance together. Benzodiazepines are the exception: sedation fades almost completely in about two weeks, while anxiety relief, memory impairment, and loss of coordination barely change. That's why the benzodiazepine card shows an effect ladder instead of one bar.": (
        "大多数药物的各项效应会同步产生耐受。苯二氮䓬类是例外：镇静作用约在两周内几乎完全减弱，而抗焦虑、记忆损害和协调受损几乎不变。因此苯二氮䓬卡片显示的是效应阶梯，而不是单一长条。",
        "大多數藥物的各項效應會同步產生耐受。苯二氮平類是例外：鎮靜作用約在兩週內幾乎完全減弱，而抗焦慮、記憶損害和協調受損幾乎不變。因此苯二氮平卡片顯示的是效應階梯，而不是單一長條。",
    ),
    "Full effect; the experience takes full focus and ordinary activity is set aside.": (
        "完全起效；体验占据全部注意力，日常活动已搁置。",
        "完全起效；體驗佔據全部注意力，日常活動已擱置。",
    ),
    "Full Profile": ("完整资料", "完整資料"),
    "Full Wardrobe": ("完整衣橱", "完整衣櫥"),
    "GABA (benzodiazepines / alcohol)": ("GABA（苯二氮䓬类 / 酒精）", "GABA（苯二氮平類 / 酒精）"),
    "GABA-A receptors are built from several α-subtypes that adapt at different rates. α1 mediates sedation and desensitizes (it uncouples, then the receptors are removed from the synapse); α5 is required for sedative tolerance to develop; α2 and α3, which mediate anxiety relief, do not adapt. A dose that no longer makes you sleepy still impairs your memory and coordination as much as it did initially, which is why doses tend to increase.": (
        "GABA-A 受体由多种 α 亚型构成，各自适应的速度不同。α1 介导镇静并会脱敏（先解偶联，随后受体被移出突触）；α5 是形成镇静耐受的必要条件；而介导抗焦虑的 α2 和 α3 不会适应。不再让你犯困的剂量对记忆和协调的损害仍与最初一样，这也是剂量往往逐渐升高的原因。",
        "GABA-A 受體由多種 α 亞型構成，各自適應的速度不同。α1 介導鎮靜並會去敏感化（先解偶聯，隨後受體被移出突觸）；α5 是形成鎮靜耐受的必要條件；而介導抗焦慮的 α2 和 α3 不會適應。不再讓你犯睏的劑量對記憶和協調的損害仍與最初一樣，這也是劑量往往逐漸升高的原因。",
    ),
    "Gabapentin, pregabalin, lamotrigine, topiramate.": (
        "加巴喷丁、普瑞巴林、拉莫三嗪、托吡酯。",
        "加巴噴丁、普瑞巴林、拉莫三嗪、托吡酯。",
    ),
    "General, dissociative, and local anesthetics used in clinical care.": (
        "临床使用的全身麻醉药、解离麻醉药与局部麻醉药。",
        "臨床使用的全身麻醉藥、解離麻醉藥與局部麻醉藥。",
    ),
    "Glaucoma drops, eye and ear medications.": (
        "青光眼滴眼液、眼科与耳科用药。",
        "青光眼眼藥水、眼科與耳科用藥。",
    ),
    "Glaucoma, pupil-dilating, and ocular medications.": (
        "青光眼、散瞳与眼科用药。",
        "青光眼、散瞳與眼科用藥。",
    ),
    "Goal: %lld/%lld": ("目标：%lld/%lld", "目標：%lld/%lld"),
    "Grouped by intended use rather than shared mechanism: compounds taken for cognition, with widely different pharmacology and mostly limited human evidence.": (
        "按用途而非共同机制归类：用于改善认知的化合物，药理机制差异很大，且多数人体证据有限。",
        "依用途而非共同機制歸類：用於改善認知的化合物，藥理機制差異很大，且多數人體證據有限。",
    ),
    "H1 antihistamines for allergy, hives, and motion sickness.": (
        "用于过敏、荨麻疹与晕动的 H1 抗组胺药。",
        "用於過敏、蕁麻疹與暈車暈船的 H1 抗組織胺藥。",
    ),
    "Have some water if you can.": ("方便的话喝点水。", "方便的話喝點水。"),
    "Heart & Blood": ("心脏与血液", "心臟與血液"),
    "Hidden entries stay recorded and still appear in Search, exports, and other Insights. Insights ▸ Usage never counts supplements, Quiet Med doses, or meds hidden here. Activity still charts them under their own class, and Quiet Med doses under Supplement.": (
        "隐藏的记录仍会保留，也会出现在搜索、导出及其他洞察中。“洞察 ▸ 使用”从不计入膳食补充剂、静默用药剂量或此处隐藏的用药；“活动”仍按各自类别绘制它们，静默用药剂量则归在“膳食补充剂”下。",
        "隱藏的記錄仍會保留，也會出現在搜尋、匯出及其他洞察中。「洞察 ▸ 使用」從不計入膳食補充劑、靜默用藥劑量或此處隱藏的用藥；「活動」仍依各自類別繪製它們，靜默用藥劑量則歸在「膳食補充劑」下。",
    ),
    "Hide Details shows only times in notifications, omitting substance names and doses.": (
        "开启“隐藏详情”后，通知中只显示时间，不显示物质名称和剂量。",
        "開啟「隱藏詳細資訊」後，通知中只顯示時間，不顯示物質名稱和劑量。",
    ),
    "Hide Details shows only times in notifications, omitting substance names and doses. On this version of Android, hiding Piru in recent apps also blocks screenshots while Lock Piru is on.": (
        "开启“隐藏详情”后，通知中只显示时间，不显示物质名称和剂量。在此 Android 版本上，开启“锁定 Piru”时在最近任务中隐藏 Piru 也会同时阻止截屏。",
        "開啟「隱藏詳細資訊」後，通知中只顯示時間，不顯示物質名稱和劑量。在此 Android 版本上，開啟「鎖定 Piru」時在最近使用的應用程式中隱藏 Piru 也會同時阻止截圖。",
    ),
    "Hide Details shows only times in notifications, widgets, and Live Activities, omitting substance names and doses.": (
        "开启“隐藏详情”后，通知、小组件和实时活动只显示时间，不显示物质名称和剂量。",
        "開啟「隱藏詳細資訊」後，通知、小工具和即時動態只顯示時間，不顯示物質名稱和劑量。",
    ),
    "High cumulative benzodiazepine doses impair memory and coordination. Stay somewhere safe.": (
        "苯二氮䓬类累积剂量较高会损害记忆和协调能力。请留在安全的地方。",
        "苯二氮平類累積劑量較高會損害記憶和協調能力。請留在安全的地方。",
    ),
    "High total: %@%@ %@ today": ("今日总量偏高：%@%@ %@", "今日總量偏高：%@%@ %@"),
    "Hours when each substance is logged": ("各物质的记录时段", "各物質的記錄時段"),
    "How heart rate changes after a dose": ("用药后心率的变化", "用藥後心率的變化"),
    "How long breaks between uses last": ("两次使用之间的间断时长", "兩次使用之間的間斷時長"),
    "How long sessions last": ("场次的持续时长", "場次的持續時長"),
    "How strong these effects are depends on how much and how often you've been using.": (
        "这些效应的强弱取决于你平时的用量和频率。",
        "這些效應的強弱取決於你平時的用量和頻率。",
    ),
    "How the drug acts in the body: which receptors and transporters it targets, and whether it activates, blocks, or modulates them. The dots show how strongly it acts at each target.": (
        "药物在体内如何起作用：它作用于哪些受体和转运体，以及它是激活、阻断还是调节它们。圆点表示在各靶点上的作用强度。",
        "藥物在體內如何起作用：它作用於哪些受體和轉運體，以及它是活化、阻斷還是調節它們。圓點表示在各標靶上的作用強度。",
    ),
    "How Tolerance Works": ("耐受的原理", "耐受的原理"),
    "How widely the drug spreads from blood into body tissues. A higher value means more enters tissues rather than staying in the blood.": (
        "药物从血液分布到身体组织的广泛程度。数值越高，意味着更多药物进入组织而非停留在血液中。",
        "藥物從血液分布到身體組織的廣泛程度。數值越高，代表更多藥物進入組織而非停留在血液中。",
    ),
    "Ibuprofen, acetaminophen, aspirin, naproxen, migraine.": (
        "布洛芬、对乙酰氨基酚、阿司匹林、萘普生、偏头痛药。",
        "布洛芬、乙醯胺酚、阿斯匹靈、萘普生、偏頭痛藥。",
    ),
    "If a dose isn't logged, send follow-up reminders after these intervals. Applies to all meds unless overridden in a med's settings.": (
        "若剂量尚未记录，将在以下间隔后发送后续提醒。适用于全部用药，可在单项用药设置中单独覆盖。",
        "若劑量尚未記錄，將在以下間隔後傳送後續提醒。適用於全部用藥，可在單項用藥設定中單獨覆寫。",
    ),
    "If distress or perceptual changes persist for days, consult a healthcare professional.": (
        "如果痛苦感或知觉变化持续数天，请咨询医疗专业人员。",
        "如果痛苦感或知覺變化持續數天，請諮詢醫療專業人員。",
    ),
    "If you feel detached or unfocused, try a grounding exercise: name 5 things you can see and 4 you can touch.": (
        "如果感到抽离或注意力涣散，可以做着陆练习：说出 5 件能看到的和 4 件能触摸到的事物。",
        "如果感到抽離或注意力渙散，可以做著陸練習：說出 5 件看得到的和 4 件摸得到的事物。",
    ),
    "Immune & Oncology": ("免疫与肿瘤", "免疫與腫瘤"),
    "Immunosuppressants, biologics, and oncology agents.": (
        "免疫抑制剂、生物制剂与肿瘤用药。",
        "免疫抑制劑、生物製劑與腫瘤用藥。",
    ),
    "Import a dose log from Google Sheets, Excel, or Numbers. Export it as CSV, then choose the file. Piru reads the columns and lets you review the results before saving.": (
        "从 Google 表格、Excel 或 Numbers 导入剂量记录。先将其导出为 CSV，再选择文件。Piru 会读取各列，并在保存前让你核对结果。",
        "從 Google 試算表、Excel 或 Numbers 匯入劑量記錄。先將其匯出為 CSV，再選擇檔案。Piru 會讀取各欄，並在儲存前讓你核對結果。",
    ),
    "Import Journal": ("导入日记", "匯入日記"),
    "In a shared session, reminds you to check on each participant at key phases of their timeline. Check-ins and quiet hours apply.": (
        "在共享场次中，在每位参与者时间轴的关键阶段提醒你关注对方状态。“状态确认提醒”和“勿扰时段”同样适用。",
        "在共享場次中，在每位參與者時間軸的關鍵階段提醒你關注對方狀態。「狀態確認提醒」和「勿擾時段」同樣適用。",
    ),
    "In an unfamiliar setting, the conditioned compensatory response does not trigger, so the same dose acts as if tolerance were lower. Heroin-tolerant rats given a familiar dose in a novel environment died at markedly higher rates than those dosed in their usual cage; the drug pharmacology was unchanged, but the conditioned cues were absent (Siegel et al., Science 1982).": (
        "在陌生环境中，条件性代偿反应不会触发，因此同样剂量的作用会像耐受更低时那样强。对海洛因已有耐受的大鼠在陌生环境中注射惯常剂量，死亡率明显高于在熟悉笼中注射者；药物药理并未改变，只是条件线索缺席了（Siegel 等，Science 1982）。",
        "在陌生環境中，條件性代償反應不會觸發，因此同樣劑量的作用會像耐受更低時那樣強。對海洛因已有耐受的大鼠在陌生環境中注射慣常劑量，死亡率明顯高於在熟悉籠中注射者；藥物藥理並未改變，只是條件線索缺席了（Siegel 等，Science 1982）。",
    ),
    "In Person": ("当面", "當面"),
    "Included unencrypted in your device backups, where it can be read.": (
        "未加密包含在你的设备备份中，可在备份处被读取。",
        "未加密包含在你的裝置備份中，可在備份處被讀取。",
    ),
    "Includes %lld min of workout (excluded from individual dose readings).": (
        "包含 %lld 分钟锻炼（单次剂量读数已排除）。",
        "包含 %lld 分鐘體能訓練（單次劑量讀數已排除）。",
    ),
    "Includes Saved Copies and your encrypted iCloud Drive backup. Folder Backup turns off, leaving its last file in the folder. Your Apple Watch clears its copy when it reconnects.": (
        "同时包含“已保存的副本”和 iCloud 云盘中的加密备份。文件夹备份会关闭，最后一份文件留在文件夹中。Apple Watch 会在重新连接时清除副本。",
        "同時包含「已儲存的副本」和 iCloud 雲碟中的加密備份。資料夾備份會關閉，最後一份檔案留在資料夾中。Apple Watch 會在重新連線時清除副本。",
    ),
    "Includes your questions, trends, and diary entries since your last visit. You choose which sections to include.": (
        "包含你的问题、趋势以及上次就诊以来的手账记录。你可以选择要包含哪些部分。",
        "包含你的問題、趨勢以及上次就診以來的手帳記錄。你可以選擇要包含哪些區塊。",
    ),
    "Prepare a visit summary with your questions, trends, and diary entries since your last visit. You choose which sections to include.": (
        "准备一份就诊摘要，包含你的问题、趋势以及上次就诊以来的手账记录。你可以选择要包含哪些部分。",
        "準備一份就診摘要，包含你的問題、趨勢以及上次就診以來的手帳記錄。你可以選擇要包含哪些區塊。",
    ),
    "Increase dopamine and noradrenaline signaling, raising alertness, focus, heart rate, and body temperature. Most act by releasing these neurotransmitters or blocking their reuptake.": (
        "增强多巴胺和去甲肾上腺素信号，提升警觉度、专注力、心率和体温。多数通过促进这些神经递质释放或阻断其再摄取起效。",
        "增強多巴胺和正腎上腺素訊號，提升警覺度、專注力、心率和體溫。多數透過促進這些神經傳導物質釋放或阻斷其再攝取起效。",
    ),
    "Induces %@, accelerating clearance of the hormones in the combined pill, patch, ring, implant, and hormonal IUD and lowering their levels. Anyone relying on hormonal contraception should consider a backup method.": (
        "可诱导 %@，加速复方口服避孕药、避孕贴片、阴道避孕环、皮下埋植剂和含激素宫内节育器中激素的清除并降低其水平。依赖激素避孕者应考虑备用避孕方式。",
        "可誘導 %@，加速複方口服避孕藥、避孕貼片、陰道避孕環、皮下植入劑和含荷爾蒙子宮內避孕器中荷爾蒙的清除並降低其濃度。依賴荷爾蒙避孕者應考慮備用避孕方式。",
    ),
    "Inhalers, decongestants, and cough medicines.": (
        "吸入剂、减充血剂与止咳药。",
        "吸入劑、鼻塞緩解藥與止咳藥。",
    ),
    "Inhalers, decongestants, cough, asthma.": (
        "吸入剂、减充血剂、止咳、哮喘。",
        "吸入劑、鼻塞緩解藥、止咳、氣喘。",
    ),
    "Initial stock": ("初始库存", "初始庫存"),
    "It receives your journal and can edit it.": (
        "它会接收你的日记，并且可以编辑。",
        "它會接收你的日記，並且可以編輯。",
    ),
    "It reverted to its previous journal, and this device is no longer linked to it.": (
        "它已恢复到之前的日记，本设备不再与其关联。",
        "它已還原到之前的日記，本裝置不再與其連結。",
    ),
    "It stops receiving journal updates. Entries already on it stay there.": (
        "它会停止接收日记更新，其上已有的记录会保留。",
        "它會停止接收日記更新，其上已有的記錄會保留。",
    ),
    "It's been a long session. Your body and brain need sleep to recover. Try to rest.": (
        "这一场已持续很久。你的身体和大脑需要睡眠来恢复，试着休息一下。",
        "這一場已持續很久。你的身體和大腦需要睡眠來恢復，試著休息一下。",
    ),
    "Journal Sync": ("日记同步", "日記同步"),
    "Journal Sync is off or couldn't start on this device.": (
        "本设备上的“日记同步”已关闭或无法启动。",
        "本裝置上的「日記同步」已關閉或無法啟動。",
    ),
    "Journal Sync is off, so you can't receive what %@ shares.": (
        "“日记同步”已关闭，因此无法接收“%@”共享的内容。",
        "「日記同步」已關閉，因此無法接收「%@」分享的內容。",
    ),
    "Keep questions for your next appointment in one place.": (
        "把下次就诊要问的问题集中记在一处。",
        "把下次就診要問的問題集中記在一處。",
    ),
    "Last 24h": ("过去 24 小时", "過去 24 小時"),
    "Latitude and longitude are swapped because the latitude column has values past 90°.": (
        "已互换纬度和经度，因为纬度列包含超过 90° 的数值。",
        "已互換緯度和經度，因為緯度欄包含超過 90° 的數值。",
    ),
    "Latitude and longitude are swapped to match the file's map links.": (
        "已互换纬度和经度，以匹配文件中的地图链接。",
        "已互換緯度和經度，以符合檔案中的地圖連結。",
    ),
    "Latitude and longitude are swapped.": ("已互换纬度和经度。", "已互換緯度和經度。"),
    "Leave empty to log the dose with an unknown amount. For a combination product, enter the number of units taken, or the volume in mL for a liquid.": (
        "留空则以“用量未知”记录此剂量。复方制剂请填写服用单位数，液体请填写毫升数。",
        "留空則以「用量未知」記錄此劑量。複方製劑請填寫服用單位數，液體請填寫毫升數。",
    ),
    "Leave empty to open the dose editor with the usual dose.": (
        "留空则打开剂量编辑器并预填常用剂量。",
        "留空則開啟劑量編輯器並預填常用劑量。",
    ),
    "Levels vary widely between people, so an uncalibrated curve is a rough estimate, not a lab measurement. One blood test fits the height; two on different days fit the shape as well. Retest after any change in dose, ester, interval, or site.": (
        "个体间水平差异很大，因此未校准的曲线只是粗略估算，并非化验结果。一次血检可拟合高度，不同日期的两次还能拟合形状。更改剂量、酯类、间隔或注射部位后请重新检测。",
        "個體間濃度差異很大，因此未校準的曲線只是粗略估算，並非檢驗結果。一次抽血可擬合高度，不同日期的兩次還能擬合形狀。更改劑量、酯類、間隔或注射部位後請重新檢測。",
    ),
    "Library Match": ("物质库匹配", "物質庫符合項目"),
    "Library Mode": ("物质库模式", "物質庫模式"),
    "License:": ("许可：", "授權："),
    "Light activity such as walking can help ease restlessness and anxiety.": (
        "散步等轻度活动有助于缓解坐立不安和焦虑。",
        "散步等輕度活動有助於緩解坐立不安和焦慮。",
    ),
    "Limited off-target effect": ("脱靶作用有限", "脫靶作用有限"),
    "Lists under Supplements, hides from timeline graphs, and silences reminders.": (
        "归入“膳食补充剂”，不在时间轴图表中显示，且提醒保持静音。",
        "歸入「膳食補充劑」，不在時間軸圖表中顯示，且提醒保持靜音。",
    ),
    "Log a few days in the Diary to compare your periods side by side.": (
        "在手账中记录几天后，即可将不同时段并排对比。",
        "在手帳中記錄幾天後，即可將不同時段並排比較。",
    ),
    "Log doses to display modeled tolerance here. This model uses only logged entries, so an empty screen says nothing about your actual tolerance.": (
        "记录剂量后即可在此查看模型推算的耐受性。该模型仅依据已记录的内容计算，因此此处为空不代表你的实际耐受情况。",
        "記錄劑量後即可在此查看模型推算的耐受性。該模型僅依據已記錄的內容計算，因此此處為空不代表你的實際耐受情況。",
    ),
    "Logged as one item: one tap records every component.": (
        "作为单个项目记录：轻点一次即可记下所有成分。",
        "作為單一項目記錄：點一下即可記下所有成分。",
    ),
    "Logging, curves, interactions, reminders, sync, backups, and all safety features are always free. Diary unlocks stay yours with or without Club.": (
        "记录、曲线、相互作用、提醒、同步、备份及所有安全功能永久免费。无论是否加入 Club，你在手账中解锁的内容都永远归你。",
        "記錄、曲線、交互作用、提醒、同步、備份及所有安全功能永久免費。無論是否加入 Club，你在手帳中解鎖的內容都永遠歸你。",
    ),
    "Lower Ki means tighter binding; Ki below 100 nM indicates high affinity.": (
        "Ki 越低表示结合越紧密；低于 100 nM 代表高亲和力。",
        "Ki 越低表示結合越緊密；低於 100 nM 代表高親和力。",
    ),
    "Many values come from animal or in vitro (cell) studies. The source tag shows which; human data is the most reliable.": (
        "许多数值来自动物或体外（细胞）研究。来源标签会标明类型；人体数据最为可靠。",
        "許多數值來自動物或體外（細胞）研究。來源標籤會標明類型；人體資料最為可靠。",
    ),
    "Markdown, notes with T+ timestamps": (
        "Markdown，带 T+ 时间戳的笔记",
        "Markdown，帶 T+ 時間戳的筆記",
    ),
    "Marks the dose with ~; the estimated amount is still used for curves.": (
        "为剂量标上 ~；估算用量仍会用于绘制曲线。",
        "為劑量標上 ~；估算用量仍會用於繪製曲線。",
    ),
    "Mass basis": ("质量基准", "質量基準"),
    "Maximum Ki": ("Ki 上限", "Ki 上限"),
    "May reduce hormonal contraception efficacy": (
        "可能降低激素避孕效果",
        "可能降低荷爾蒙避孕效果",
    ),
    "mCPP acts differently on serotonin receptors than trazodone. It tends to cause activation or anxiety rather than sedation, which helps explain why trazodone's later effects can differ from its initial sedating onset.": (
        "mCPP 对血清素受体的作用方式不同于曲唑酮。它更常引起激活感或焦虑而非镇静，这也解释了为什么曲唑酮后段效应可能与最初的镇静起效不同。",
        "mCPP 對血清素受體的作用方式不同於曲唑酮。它更常引起活化感或焦慮而非鎮靜，這也解釋了為什麼曲唑酮後段效應可能與最初的鎮靜起效不同。",
    ),
    "Measured from": ("计时起点", "計時起點"),
    "Measures the concentration needed to activate or block the target, rather than only bind to it. These values are typically about 10× higher than binding affinity, so the dots use a matching scale (under 1 µM strong, over 10 µM weak).": (
        "衡量激活或阻断靶点（而不仅是结合）所需的浓度。这类数值通常比结合亲和力高约 10 倍，因此圆点采用相应标尺（低于 1 µM 为强，高于 10 µM 为弱）。",
        "衡量活化或阻斷標靶（而不僅是結合）所需的濃度。這類數值通常比結合親和力高約 10 倍，因此圓點採用相應標尺（低於 1 µM 為強，高於 10 µM 為弱）。",
    ),
    "Mechanism and pharmacokinetics expanded by default, with receptor names in the Tolerance tool.": (
        "默认展开作用机制和药代动力学，并在耐受性工具中显示受体名称。",
        "預設展開作用機制和藥物動力學，並在耐受性工具中顯示受體名稱。",
    ),
    "Median %@, about the same": ("中位数 %@，差不多", "中位數 %@，差不多"),
    "Median %@, entries: %lld": ("中位数 %@，%lld 条记录", "中位數 %@，%lld 筆記錄"),
    "Median %@, higher than before": ("中位数 %@，高于之前", "中位數 %@，高於之前"),
    "Median %@, lower than before": ("中位数 %@，低于之前", "中位數 %@，低於之前"),
    "Medical class": ("医疗类别", "醫療類別"),
    "Medical shows approved medicines and supplements with local brand names first, and hides recreational and research compounds from browsing and search.": (
        "“医疗”模式显示获批药物与补充剂，优先显示本地商品名，并在浏览和搜索中隐藏娱乐性与研究用化合物。",
        "「醫療」模式顯示核准藥物與補充劑，優先顯示本地商品名，並在瀏覽和搜尋中隱藏娛樂性與研究用化合物。",
    ),
    "Medication ID": ("用药 ID", "用藥 ID"),
    "Medication Reminders": ("用药提醒", "用藥提醒"),
    "Medications for ADHD, narcolepsy, and daytime wakefulness.": (
        "用于 ADHD、发作性睡病及日间促醒的药物。",
        "用於 ADHD、猝睡症及日間促醒的藥物。",
    ),
    "Memantine, amantadine, pramipexole, selegiline.": (
        "美金刚、金刚烷胺、普拉克索、司来吉兰。",
        "美金剛、金剛烷胺、普拉克索、司來吉蘭。",
    ),
    "Mental Health & Sleep": ("精神心理与睡眠", "身心與睡眠"),
    "Meprobamate is a long-acting, barbiturate-like sedative in its own right. It acts more like a classic CNS depressant than carisoprodol, and accounts for much of the sedation and dependence potential.": (
        "甲丙氨酯本身就是一种长效、类巴比妥的镇静剂。它比卡立普多更接近经典中枢抑制药，大部分镇静作用与依赖风险均源于此。",
        "甲丙氨酯本身就是一種長效、類巴比妥的鎮靜劑。它比卡立普多更接近經典中樞抑制藥，大部分鎮靜作用與依賴風險均源於此。",
    ),
    "Merge keeps your current entries and adds entries from the backup. Replace moves your current journal to Saved Copies, then restores only the backup.": (
        "“合并”会保留当前记录并加入备份中的记录。“替换”会先将当前日记移至“已保存的副本”，再仅恢复备份内容。",
        "「合併」會保留目前記錄並加入備份中的記錄。「取代」會先將目前日記移至「已儲存的副本」，再僅還原備份內容。",
    ),
    "Merges repeated doses of the same substance into one curve.": (
        "将同一物质的重复剂量合并为一条曲线。",
        "將同一物質的重複劑量合併為一條曲線。",
    ),
    "Metabolism & Hormones": ("代谢与激素", "代謝與荷爾蒙"),
    "Methylphenidate and alcohol together form ethylphenidate, an active stimulant your body makes only while both are present. It is more dopamine-selective and lasts somewhat longer than methylphenidate, extending the stimulant effect.": (
        "哌甲酯与酒精同用会生成乙苯哌酯，这是一种仅在两者同时存在时体内才生成的活性兴奋剂。它对多巴胺选择性更高，持续时间也略长于哌甲酯，会延长兴奋效应。",
        "派醋甲酯與酒精併用會生成乙苯哌酯，這是一種僅在兩者同時存在時體內才生成的活性興奮劑。它對多巴胺選擇性更高，持續時間也略長於派醋甲酯，會延長興奮效應。",
    ),
    "Minimum substances before curves split into lanes.": (
        "曲线拆分为独立泳道所需的最少物质数。",
        "曲線拆分為獨立泳道所需的最少物質數。",
    ),
    "Minor off-target effect": ("轻微脱靶作用", "輕微脫靶作用"),
    "Minutes for each phase. Leave a phase blank to skip it; the timeline estimates missing phases from the ones you enter. Leave Total blank to sum the phases.": (
        "各阶段的分钟数。某阶段留空即可跳过，时间轴会根据已填阶段估算缺失部分。总时长留空则自动按各阶段求和。",
        "各階段的分鐘數。某階段留空即可跳過，時間軸會根據已填階段估算缺失部分。總時長留空則自動依各階段加總。",
    ),
    "Mixed date formats found: %lld read day first, %lld month first. Check the date order.": (
        "检测到混合日期格式：%lld 条为日在前，%lld 条为月在前。请检查日期顺序。",
        "偵測到混合日期格式：%lld 筆為日在前，%lld 筆為月在前。請檢查日期順序。",
    ),
    "Modeled combined load across your logged GABAergics, relative to your recent peak. Alcohol is included; it acts on the receptor at a different site.": (
        "你记录的 GABA 能物质的模型推算合并负荷，相对于你近期的峰值。酒精也计入其中，它作用于该受体的不同位点。",
        "你記錄的 GABA 能物質的模型推算合併負荷，相對於你近期的峰值。酒精也計入其中，它作用於該受體的不同位點。",
    ),
    "Modeled effect reduction": ("模型推算效应减弱", "模型推算效應減弱"),
    "Modeled effect reduction vs. no tolerance. Curves assume no further doses are logged. Under %@ counts as near baseline.": (
        "相对于无耐受时的模型推算效应减弱。曲线假设不再记录新剂量。低于 %@ 视为接近基线。",
        "相對於無耐受時的模型推算效應減弱。曲線假設不再記錄新劑量。低於 %@ 視為接近基線。",
    ),
    "Modeled effect reduction vs. no tolerance. Solid line: scheduled My Meds doses; dashed line: no further doses. Under %@ counts as near baseline.": (
        "相对于无耐受时的模型推算效应减弱。实线按“我的用药”计划剂量推算，虚线假设不再用药。低于 %@ 视为接近基线。",
        "相對於無耐受時的模型推算效應減弱。實線依「我的用藥」排程劑量推算，虛線假設不再用藥。低於 %@ 視為接近基線。",
    ),
    "Modeled load on each receptor mechanism over time": (
        "各受体机制随时间的模型负荷",
        "各受體機制隨時間的模型負荷",
    ),
    "Modeled load relative to your recent peak": (
        "相对于近期峰值的模型负荷",
        "相對於近期峰值的模型負荷",
    ),
    "Modeled Tolerance & Load": ("模型推算耐受与负荷", "模型推算耐受與負荷"),
    "moderate variation": ("中等波动", "中等波動"),
    "Monitored alongside hematocrit with testosterone. Plots your measured values only.": (
        "使用睾酮期间与血细胞比容一同监测。仅绘制你的实测数值。",
        "使用睪固酮期間與血球容積比一同監測。僅繪製你的實測數值。",
    ),
    "Moving to a different room or setting can shift your state of mind.": (
        "换个房间或环境，有助于转换心境。",
        "換個房間或環境，有助於轉換心境。",
    ),
    "Muscle Relaxants": ("肌松药", "肌肉鬆弛劑"),
    "Mutes all notifications without changing your settings.": (
        "将所有通知静音，且保留下方的各项设置。",
        "將所有通知靜音，且保留下方的各項設定。",
    ),
    "Name for this person": ("此人的名称", "此人的名稱"),
    "Navigate the timeline": ("浏览时间轴", "瀏覽時間軸"),
    "Near usual bedtime": ("接近平时就寝时间", "接近平時就寢時間"),
    "Needs Review": ("需要核对", "需要核對"),
    "Neurology & Movement": ("神经与运动系统", "神經與運動系統"),
    "Never marked missed. Setting a daily limit enables cumulative dose warnings.": (
        "不会标记为漏服。设置每日上限后可启用累积剂量警告。",
        "不會標記為漏服。設定每日上限後可啟用累積劑量警告。",
    ),
    "Next 24h": ("接下来 24 小时", "接下來 24 小時"),
    "no comparable compounds": ("无同类可比化合物", "無同類可比化合物"),
    "No contacts yet. Pair with someone to share this session.": (
        "还没有联系人。先与对方配对，即可分享此场次。",
        "還沒有聯絡人。先與對方配對，即可分享此場次。",
    ),
    "No Custom Substances": ("暂无自定义物质", "尚無自訂物質"),
    "No date in this file confirms whether the day or month comes first, so dates are read as %@.": (
        "此文件中没有可判断日在前还是月在前的日期，因此按 %@ 读取。",
        "此檔案中沒有可判斷日在前還是月在前的日期，因此依 %@ 讀取。",
    ),
    "No date in this file confirms whether the day or month comes first. Check a date you know.": (
        "此文件中没有可判断日在前还是月在前的日期。请对照一个你确认的日期核对。",
        "此檔案中沒有可判斷日在前還是月在前的日期。請對照一個你確認的日期核對。",
    ),
    "No Diary entries yet": ("手账还没有记录", "手帳還沒有記錄"),
    "No dose levels available": ("暂无可用剂量档位", "暫無可用劑量檔位"),
    "No dose references are available.": ("暂无可用的剂量参考。", "暫無可用的劑量參考。"),
    "No Doses Selected": ("未选择剂量", "未選擇劑量"),
    "No entries could be classified by dose level": (
        "没有可按剂量档位分级的记录",
        "沒有可依劑量檔位分級的記錄",
    ),
    "No injectable ester data is available.": ("暂无注射用酯类数据。", "暫無注射用酯類資料。"),
    "No modeled receptor load at this time": (
        "此刻没有模型推算的受体负荷",
        "此刻沒有模型推算的受體負荷",
    ),
    "No Other Sessions": ("没有其他场次", "沒有其他場次"),
    "No response from %@. Check the address and verify the server is running.": (
        "%@ 无响应。请检查地址，并确认服务器正在运行。",
        "%@ 無回應。請檢查位址，並確認伺服器正在執行。",
    ),
    "No substance named “%@” was found.": ("未找到名为“%@”的物质。", "找不到名為「%@」的物質。"),
    "Non-opioid pain relief: NSAIDs, acetaminophen.": (
        "非阿片类镇痛：NSAID、对乙酰氨基酚。",
        "非鴉片類止痛：NSAID、乙醯胺酚。",
    ),
    "None flagged for active doses": ("当前活跃剂量间未发现标记", "目前活躍劑量間未發現標記"),
    "None of your logged doses currently contribute to a modeled mechanism. This model uses only logged entries, so an empty screen says nothing about your actual tolerance.": (
        "你记录的剂量当前均未计入可建模机制。该模型仅依据已记录的内容计算，因此此处为空不代表你的实际耐受情况。",
        "你記錄的劑量目前均未計入可建模機制。該模型僅依據已記錄的內容計算，因此此處為空不代表你的實際耐受情況。",
    ),
    "None of your logged substances in this range act on a modeled mechanism.": (
        "此范围内记录的物质均不作用于可建模机制。",
        "此範圍內記錄的物質均不作用於可建模機制。",
    ),
    "Noribogaine is long-acting and has a different profile from ibogaine, with stronger serotonin reuptake inhibition and κ-opioid activity. It accounts for much of the prolonged after-effects.": (
        "去甲伊博格碱作用时间长，药理特征与伊博格碱不同，具有更强的血清素再摄取抑制和 κ-阿片活性。持续较久的后续效应很大程度上由它引起。",
        "去甲伊博格鹼作用時間長，藥理特徵與伊博格鹼不同，具有更強的血清素再攝取抑制和 κ-鴉片活性。持續較久的後續效應很大程度上由它引起。",
    ),
    "Norquetiapine adds noradrenaline reuptake inhibition and antidepressant-like activity, which quetiapine largely lacks, producing effects distinct from quetiapine's primarily sedating profile.": (
        "去甲喹硫平增加了去甲肾上腺素再摄取抑制和抗抑郁样活性，而喹硫平本身基本不具备这些作用，因此其效应不同于喹硫平以镇静为主的特征。",
        "去甲奎硫平增加了正腎上腺素再攝取抑制和抗憂鬱樣活性，而奎硫平本身基本不具備這些作用，因此其效應不同於奎硫平以鎮靜為主的特徵。",
    ),
    "Nortriptyline is a marketed antidepressant in its own right and is more noradrenergic than amitriptyline, so it tends to be more activating than the parent drug.": (
        "去甲替林本身就是一种上市抗抑郁药，比阿米替林更偏向去甲肾上腺素，因此往往比母体药物更具激活性。",
        "去甲替林本身就是一種上市抗憂鬱藥，比阿米替林更偏向正腎上腺素，因此往往比母體藥物更具活化性。",
    ),
    "Notes and check-ins": ("笔记与状态确认", "筆記與狀態確認"),
    "Nothing is deleted. This device keeps its journal and stops syncing with your other devices. To sync with them again, add it back.": (
        "不会删除任何数据。本设备会保留自己的日记，并停止与你的其他设备同步。如需再次同步，重新添加即可。",
        "不會刪除任何資料。本裝置會保留自己的日記，並停止與你的其他裝置同步。如要再次同步，重新加入即可。",
    ),
    "Nothing is deleted. This device keeps its journal, and you can reconnect your other devices with a code.": (
        "不会删除任何数据。本设备会保留自己的日记，你可以用代码重新连接其他设备。",
        "不會刪除任何資料。本裝置會保留自己的日記，你可以用代碼重新連線其他裝置。",
    ),
    "Nothing is shared until you choose what to share.": (
        "在你选择要共享的内容之前，不会共享任何数据。",
        "在你選擇要分享的內容之前，不會分享任何資料。",
    ),
    "Notifications at estimated onset, come-up, and peak for your logged doses.": (
        "在你记录剂量的预计起效、上升期和高峰期发送通知。",
        "在你記錄劑量的預計起效、上升期和高峰期傳送通知。",
    ),
    "NSAIDs, acetaminophen, aspirin, and migraine therapies.": (
        "非甾体抗炎药、对乙酰氨基酚、阿司匹林与偏头痛用药。",
        "非類固醇消炎藥、乙醯胺酚、阿斯匹靈與偏頭痛用藥。",
    ),
    "Numbers like 1,250 can mean a decimal or thousands. They are interpreted with a decimal comma (1,250 = 1.25). Check the decimal mark: rows %@.": (
        "像 1,250 这样的数字既可能表示小数，也可能表示千位。当前已按小数逗号解析（1,250 = 1.25）。请检查小数点符号：第 %@ 行。",
        "像 1,250 這樣的數字既可能表示小數，也可能表示千位。目前已依小數逗號解析（1,250 = 1.25）。請檢查小數點符號：第 %@ 列。",
    ),
    "Numbers like 1,250 can mean a decimal or thousands. They are interpreted with a decimal point (1,250 = 1250). Check the decimal mark: rows %@.": (
        "像 1,250 这样的数字既可能表示小数，也可能表示千位。当前已按小数点解析（1,250 = 1250）。请检查小数点符号：第 %@ 行。",
        "像 1,250 這樣的數字既可能表示小數，也可能表示千位。目前已依小數點解析（1,250 = 1250）。請檢查小數點符號：第 %@ 列。",
    ),
    "Often misrepresented as MDMA, it is pharmacologically a reuptake blocker: longer-acting, more stimulating and anxiogenic, and more dangerous when redosed like an empathogen.": (
        "常被冒充为 MDMA，但药理上属于再摄取抑制剂：作用更持久、更偏兴奋与致焦虑，若按共情剂的方式补服会更危险。",
        "常被冒充為 MDMA，但藥理上屬於再攝取抑制劑：作用更持久、更偏興奮與致焦慮，若依共情劑的方式補服會更危險。",
    ),
    "On that device, open Settings ▸ Devices & Backup ▸ Your Devices to show a code.": (
        "在那台设备上打开“设置 ▸ 设备与备份 ▸ 你的设备”以显示代码。",
        "在那部裝置上開啟「設定 ▸ 裝置與備份 ▸ 你的裝置」以顯示代碼。",
    ),
    "On your other device, open Piru and go to Settings ▸ Devices & Backup ▸ Your Devices ▸ Connect with a Code.": (
        "在另一台设备上打开 Piru，前往“设置 ▸ 设备与备份 ▸ 你的设备 ▸ 用代码连接”。",
        "在另一部裝置上開啟 Piru，前往「設定 ▸ 裝置與備份 ▸ 你的裝置 ▸ 用代碼連線」。",
    ),
    "Once a compensatory response is conditioned, encountering those cues without the drug triggers the response unopposed. The result feels like the opposite of the drug's effects: a stimulant's familiar setting without the stimulant can produce fatigue, and an opioid's without the opioid can produce aches. This is one mechanism behind situational withdrawal.": (
        "一旦代偿反应形成条件反射，在未用药时遇到这些线索就会单独触发该反应。其体验恰似药效的反面：在熟悉环境中不用兴奋剂可能感到疲惫，不用阿片类可能感到酸痛。这就是情境性戒断的机制之一。",
        "一旦代償反應形成條件反射，在未用藥時遇到這些線索就會單獨觸發該反應。其體驗恰似藥效的反面：在熟悉環境中不用興奮劑可能感到疲憊，不用鴉片類可能感到痠痛。這就是情境性戒斷的機制之一。",
    ),
    "One modeled dose. Feeling peaks around hour %lld, while wakefulness delays sleep by about %@.": (
        "单次剂量模型。感受约在第 %lld 小时达峰，而清醒感会让入睡推迟约 %@。",
        "單次劑量模型。感受約在第 %lld 小時達峰，而清醒感會讓入睡延後約 %@。",
    ),
    "One of you scans the other's invite. Nothing is shared until you choose what to share.": (
        "一方扫描另一方的邀请即可。在你选择要共享的内容之前，不会共享任何数据。",
        "一方掃描另一方的邀請即可。在你選擇要分享的內容之前，不會分享任何資料。",
    ),
    "One-Page Summary": ("一页摘要", "一頁摘要"),
    "Only for your own devices. The device receives your full journal and can edit it.": (
        "仅限你自己的设备。该设备会接收你的完整日记，并且可以编辑。",
        "僅限你自己的裝置。該裝置會接收你的完整日記，並且可以編輯。",
    ),
    "Only Piru appears in the image. No journal data is included.": (
        "图片中只有 Piru，不包含任何日记数据。",
        "圖片中只有 Piru，不包含任何日記資料。",
    ),
    "Open Journal": ("打开日记", "開啟日記"),
    "Opens a comparison with your other days": ("打开与其他日子的对照", "開啟與其他日子的對照"),
    "Opens Piru to a new note or the summary for your most recent session.": (
        "在 Piru 中打开最近场次的新备注或总结。",
        "在 Piru 中開啟最近場次的新備註或總結。",
    ),
    "Opens Piru to Inventory, Interactions, Timeline, or My Meds.": (
        "在 Piru 中打开库存、相互作用、时间轴或我的用药。",
        "在 Piru 中開啟庫存、交互作用、時間軸或我的用藥。",
    ),
    "Opens Piru with a dose ready in Quick Log to review and save.": (
        "打开 Piru 并在快捷记录中预填剂量，供你核对并保存。",
        "開啟 Piru 並在快捷記錄中預填劑量，供你核對並儲存。",
    ),
    "Opens session graphs at full height. When off, expand them from the graph menu.": (
        "默认以完整高度展开场次图表。关闭后可从图表菜单展开。",
        "預設以完整高度展開場次圖表。關閉後可從圖表選單展開。",
    ),
    "Opioid Analgesics": ("阿片类镇痛药", "鴉片類止痛藥"),
    "Opioid Equivalence": ("阿片等效换算", "鴉片等效換算"),
    "Opioid, alcohol, and nicotine dependence treatments and reversal agents.": (
        "阿片、酒精与尼古丁依赖治疗药及拮抗剂。",
        "鴉片、酒精與尼古丁依賴治療藥及拮抗劑。",
    ),
    "Optional baseline serum level. Assumes first dose today.": (
        "可选的基线血清水平。默认假设今天为首次给药。",
        "可選的基線血清濃度。預設假設今天為首次給藥。",
    ),
    "Optional. Used for active-substance and clearance estimates.": (
        "可选。用于估算体内活性物质与清除过程。",
        "可選。用於估算體內活性物質與清除過程。",
    ),
    "Other antidepressant classes": ("其他抗抑郁药类别", "其他抗憂鬱藥類別"),
    "Other Medicines": ("其他药物", "其他藥物"),
    "Out-of-range coordinates were skipped: rows %@.": (
        "已跳过超出范围的坐标：第 %@ 行。",
        "已略過超出範圍的座標：第 %@ 列。",
    ),
    "Outfits": ("造型", "造型"),
    "Over 24h": ("历时 24 小时", "歷時 24 小時"),
    "Oxycodone, morphine, tramadol, hydrocodone.": (
        "羟考酮、吗啡、曲马多、氢可酮。",
        "羥二氫可待因酮、嗎啡、特拉瑪竇、二氫可待因酮。",
    ),
    "Pain & Fever": ("镇痛与退热", "止痛與退燒"),
    "Pain & Inflammation": ("疼痛与炎症", "疼痛與發炎"),
    "Parkinson's, Alzheimer's, and neuromuscular medications.": (
        "帕金森病、阿尔茨海默病与神经肌肉用药。",
        "巴金森氏症、阿茲海默症與神經肌肉用藥。",
    ),
    "peak vs. single dose": ("峰值较单次剂量", "峰值較單次劑量"),
    "Pharmacology Table": ("药理学总表", "藥理學總表"),
    "Pipe or Bong": ("烟斗或水烟壶", "菸斗或水菸壺"),
    "Piru cannot assess emergencies. Call or text a service above to reach a trained responder.": (
        "Piru 无法评估紧急情况。请拨打或发短信联系上方服务，与受过培训的应急人员取得联系。",
        "Piru 無法評估緊急情況。請撥打電話或傳送簡訊聯繫上方服務，與受過訓練的應變人員取得聯繫。",
    ),
    "Piru Club is active. Thanks for supporting Piru.": (
        "Piru Club 已启用。感谢支持 Piru。",
        "Piru Club 已啟用。感謝支持 Piru。",
    ),
    "Piru connects to backup servers over HTTPS only.": (
        "Piru 仅通过 HTTPS 连接备份服务器。",
        "Piru 僅透過 HTTPS 連線至備份伺服器。",
    ),
    "Piru couldn't create your invite because Keychain is locked or unavailable.": (
        "钥匙串已锁定或不可用，Piru 无法创建你的邀请。",
        "鑰匙圈已鎖定或無法使用，Piru 無法建立你的邀請。",
    ),
    "Piru couldn't open your journal file this time, so these counts reflect temporary storage. Your saved file remains on this device, and anything logged now will be lost when Piru closes.": (
        "Piru 这次未能打开你的日记文件，因此这些计数来自临时存储。你已保存的文件仍在设备上，现在记录的内容会在关闭 Piru 时丢失。",
        "Piru 這次未能開啟你的日記檔案，因此這些計數來自暫時儲存空間。你已儲存的檔案仍在裝置上，現在記錄的內容會在關閉 Piru 時遺失。",
    ),
    "Piru couldn't open your journal this time, so it's running with temporary storage. **Nothing has been deleted.** Your doses and sessions are safe on this device and a future update will restore them automatically.\n\nSending diagnostic logs helps fix this faster. They describe the storage issue only, never your dose data.": (
        "Piru 这次未能打开你的日记，当前以临时存储运行。**没有任何数据被删除。**你的剂量和场次仍安全留在此设备上，后续更新会自动恢复。\n\n发送诊断日志有助于更快修复此问题。日志仅描述存储故障本身，绝不包含你的剂量数据。",
        "Piru 這次未能開啟你的日記，目前以暫時儲存空間執行。**沒有任何資料被刪除。**你的劑量和場次仍安全留在此裝置上，後續更新會自動還原。\n\n傳送診斷記錄檔有助於更快修正此問題。記錄檔僅描述儲存問題本身，絕不包含你的劑量資料。",
    ),
    "Piru couldn't read the backup on this device. It remains unchanged, and no new backup will replace it until it can be opened.": (
        "Piru 无法读取本设备上的备份。该备份保持不变，在能够打开前不会被新备份替换。",
        "Piru 無法讀取本裝置上的備份。該備份維持不變，在能夠開啟前不會被新備份取代。",
    ),
    "Piru couldn't start syncing on this device. Unlock it and try again.": (
        "Piru 无法在此设备上启动同步。请解锁后重试。",
        "Piru 無法在此裝置上啟動同步。請解鎖後再試一次。",
    ),
    "Piru is a personal record and a general reference, provided as is and without warranty of any kind. It is not medical advice or a medical device, and is not for diagnosis, treatment, dosing decisions, or emergencies.": (
        "Piru 是个人记录与通用参考工具，按原样提供，不附带任何形式的保证。它不是医疗建议，也不是医疗器械，不用于诊断、治疗、剂量决策或紧急情况。",
        "Piru 是個人紀錄與通用參考工具，依原樣提供，不附帶任何形式的保證。它不是醫療建議，也不是醫療器材，不用於診斷、治療、劑量決策或緊急情況。",
    ),
    "Places overlapping curves into one lane per substance.": (
        "将重叠的曲线按每种物质分入各自泳道。",
        "將重疊的曲線依每種物質分入各自泳道。",
    ),
    "Plain names, with pharmacology sections collapsed until you open them.": (
        "使用通俗名称，药理学板块默认收起，需要时再展开。",
        "使用通俗名稱，藥理學區塊預設收合，需要時再展開。",
    ),
    "plus or minus %@ %@": ("正负 %@ %@", "正負 %@ %@"),
    "Point the camera at a medication package (brand, printed name, or barcode) to open its library entry with pharmacology, dose ranges, and interactions.": (
        "将相机对准药品包装（商品名、印刷名称或条码），即可在物质库中查看其药理学、剂量范围与相互作用。",
        "將相機對準藥品包裝（商品名、印刷名稱或條碼），即可在物質庫中查看其藥理學、劑量範圍與交互作用。",
    ),
    "Pre-fill a Substance": ("预填物质", "預填物質"),
    "Predictable tolerance that builds steadily with regular use.": (
        "规律使用时会稳定、可预期地形成的耐受。",
        "規律使用時會穩定、可預期地形成的耐受。",
    ),
    "Prescription and OTC treatments for skin conditions.": (
        "皮肤问题的处方与非处方用药。",
        "皮膚問題的處方與非處方用藥。",
    ),
    "Prescription anxiety, panic, and insomnia medications.": (
        "用于焦虑、惊恐与失眠的处方药物。",
        "用於焦慮、恐慌與失眠的處方藥物。",
    ),
    "Prescription opioid analgesics used for moderate to severe pain.": (
        "用于中重度疼痛的处方阿片类镇痛药。",
        "用於中重度疼痛的處方鴉片類止痛藥。",
    ),
    "Primary source · citation only": ("一手来源 · 仅引用信息", "第一手來源 · 僅引用資訊"),
    "Product name (e.g. Ibuprofen + Caffeine)": (
        "制剂名称（如布洛芬 + 咖啡因）",
        "製劑名稱（如布洛芬 + 咖啡因）",
    ),
    "Profiles match by ID, so renaming a profile keeps its identity. Choose how to restore each one.": (
        "个人资料按 ID 匹配，重命名后仍保持同一身份。请选择每一份的恢复方式。",
        "個人檔案依 ID 比對，重新命名後仍維持同一身分。請選擇每一份的還原方式。",
    ),
    "Promote wakefulness without the dopaminergic surge of a classical stimulant. The exact mechanism is still debated; the effect is alertness with little euphoria.": (
        "促进清醒，而不产生经典兴奋剂那样的多巴胺激增。确切机制仍有争议；效果表现为警觉，少有欣快感。",
        "促進清醒，而不產生經典興奮劑那樣的多巴胺激增。確切機制仍有爭議；效果表現為警覺，少有欣快感。",
    ),
    "Protect Files When iPad Locks": ("iPad 锁定时保护文件", "iPad 鎖定時保護檔案"),
    "Protect Files When iPhone Locks": ("iPhone 锁定时保护文件", "iPhone 鎖定時保護檔案"),
    "Published after-effect profiles by substance class. General reference only, not medical advice.": (
        "按物质类别整理的已发表后续效应概况。仅供一般参考，非医疗建议。",
        "依物質類別整理的已發表後續效應概況。僅供一般參考，非醫療建議。",
    ),
    "Published reproduction": ("公开转载", "公開轉載"),
    "Quetiapine, aripiprazole, olanzapine, lithium.": (
        "喹硫平、阿立哌唑、奥氮平、锂。",
        "奎硫平、阿立哌唑、奧氮平、鋰。",
    ),
    "Quiet Med": ("静默用药", "靜默用藥"),
    "Quiet Med reminders arrive silently with no vibration and without waking the Lock Screen. If Scheduled Summary is enabled, they are grouped there.": (
        "静默用药提醒会无声送达，不振动也不点亮锁定屏幕。如果启用了定时摘要，会归入其中。",
        "靜默用藥提醒會無聲送達，不震動也不亮起鎖定畫面。如果已啟用排程摘要，會歸入其中。",
    ),
    "Racemic": ("外消旋", "外消旋"),
    "Rain, stars, garden, and library backgrounds for Piru, plus custom app icons.": (
        "为 Piru 解锁雨夜、星空、花园和书房背景，以及自定义 App 图标。",
        "為 Piru 解鎖雨夜、星空、花園和書房背景，以及自訂 App 圖示。",
    ),
    "Raise serotonin, noradrenaline, or dopamine signaling over weeks rather than hours. This class matters most here for which other substances it blocks or combines with.": (
        "在数周而非数小时内提升血清素、去甲肾上腺素或多巴胺信号。本类药物在此最值得关注的是它会阻断或叠加哪些其他物质。",
        "在數週而非數小時內提升血清素、正腎上腺素或多巴胺訊號。本類藥物在此最值得關注的是它會阻斷或疊加哪些其他物質。",
    ),
    "Raises noradrenaline and serotonin release by blocking the α₂ autoreceptors that normally limit release, instead of blocking reuptake. The H₁ block alongside it causes sedation and increased appetite.": (
        "通过阻断原本抑制释放的 α₂ 自身受体来增加去甲肾上腺素和血清素释放，而非阻断再摄取。同时伴随的 H₁ 阻断会引起镇静和食欲增加。",
        "透過阻斷原本抑制釋放的 α₂ 自身受體來增加正腎上腺素和血清素釋放，而非阻斷再攝取。同時伴隨的 H₁ 阻斷會引起鎮靜和食慾增加。",
    ),
    "Rate whether a dose worked as usual during a check-in. After a few ratings, compare results by dose, time of day, weekday, and prior caffeine.": (
        "在状态确认中评价这次剂量是否像平时一样起效。记录几次评分后，即可按剂量、时段、星期和之前是否摄入咖啡因来对比结果。",
        "在狀態確認中評價這次劑量是否像平時一樣起效。記錄幾次評分後，即可依劑量、時段、星期和之前是否攝取咖啡因來比較結果。",
    ),
    "Ratings before: %lld": ("之前评分数：%lld", "之前評分數：%lld"),
    "Ratings now: %lld": ("当前评分数：%lld", "目前評分數：%lld"),
    "Reach out to someone you trust. You don't have to explain everything.": (
        "联系一个你信任的人，不必解释所有事情。",
        "聯繫一個你信任的人，不必解釋所有事情。",
    ),
    "Read experience reports on FreeOD Wiki": (
        "在 FreeOD Wiki 阅读体验报告",
        "在 FreeOD Wiki 閱讀體驗報告",
    ),
    "Ready to log": ("待记录", "待記錄"),
    "Receptor subtypes adapt at different rates": (
        "不同受体亚型的适应速度各异",
        "不同受體亞型的適應速度各異",
    ),
    "Receptors and enzymes adapt, reducing sensitivity to the drug. This is the tolerance most people mean, and what the bar on each card shows. Sensitivity returns after stopping at a rate that depends on the receptor system.": (
        "受体和酶会逐渐适应，降低对药物的敏感度。这就是人们通常所说的耐受，也是每张卡片长条所展示的内容。停用后敏感度会逐步恢复，快慢取决于对应的受体系统。",
        "受體和酵素會逐漸適應，降低對藥物的敏感度。這就是人們通常所說的耐受，也是每張卡片長條所顯示的內容。停用後敏感度會逐步恢復，快慢取決於對應的受體系統。",
    ),
    "Record is accurate": ("今日记录无误", "今日記錄無誤"),
    "Note the time since your last injection when blood is drawn: peak and trough levels differ widely.": (
        "采血时记下距上次注射的时间：峰值与谷值水平差异很大。",
        "抽血時記下距上次注射的時間：峰值與谷值濃度差異很大。",
    ),
    "Recovers in about a week": ("约一周内恢复", "約一週內恢復"),
    "Recovers over a month or more": ("需一个月以上恢复", "需一個月以上恢復"),
    "Recovery Basics": ("恢复基础", "恢復基礎"),
    "Reduce excessive neuronal firing through sodium-channel blockade, GABA enhancement, or SV2A binding, depending on the drug.": (
        "视具体药物而定，通过阻断钠通道、增强 GABA 或结合 SV2A 来减少神经元过度放电。",
        "視具體藥物而定，透過阻斷鈉離子通道、增強 GABA 或結合 SV2A 來減少神經元過度放電。",
    ),
    "Reference timing from a published chart, with each phase measured from the dose. Used for your session curve only when no other source covers this route; unknown phases are not estimated.": (
        "来自已发表图表的参考时间，各阶段均自给药起计。仅在没有其他来源覆盖此途径时用于绘制场次曲线；未知阶段不作估算。",
        "來自已發表圖表的參考時間，各階段均自給藥起計。僅在沒有其他來源涵蓋此途徑時用於繪製場次曲線；未知階段不作估算。",
    ),
    "Reminders arrive at each scheduled time. Quiet Meds share one reminder per time of day; logging a dose clears its follow-ups.": (
        "提醒会在每个计划时间送达。静默用药在每个时段共用一条提醒；记录剂量后会清除其后续提醒。",
        "提醒會在每個排程時間送達。靜默用藥在每個時段共用一則提醒；記錄劑量後會清除其後續提醒。",
    ),
    "Remote": ("远程", "遠端"),
    "Remove All": ("全部移除", "全部移除"),
    "Remove Entry": ("移除记录", "移除記錄"),
    "Remove this entry?": ("要移除这条记录吗？", "要移除這筆記錄嗎？"),
    "Removes this group’s meds from log": ("将该组用药移出待记录列表", "將該組用藥移出待記錄清單"),
    "Repeated doses accumulate faster than expected": (
        "重复用药的蓄积速度快于预期",
        "重複用藥的蓄積速度快於預期",
    ),
    "Requesting…": ("正在请求…", "正在請求…"),
    "Required before Piru can send reminders or alerts.": (
        "需要开启通知权限，Piru 才能发送提醒或警报。",
        "需要開啟通知權限，Piru 才能傳送提醒或警示。",
    ),
    "Rest when fatigued": ("感到疲惫时及时休息", "感到疲憊時及時休息"),
    "Restart Piru to see your pre-merge journal.": (
        "重新启动 Piru 即可查看合并前的日记。",
        "重新啟動 Piru 即可查看合併前的日記。",
    ),
    "Restricted": ("限制使用", "限制使用"),
    "Rows skipped": ("已跳过行数", "已略過列數"),
    "Saturable absorption: exposure climbs more slowly than dose": (
        "可饱和吸收：暴露量增长慢于剂量",
        "可飽和吸收：暴露量增長慢於劑量",
    ),
    "Save Outfit": ("保存造型", "儲存造型"),
    "Saved for today.": ("今天已保存。", "今天已儲存。"),
    "Saved without a numeric dose. Excluded from level curves, totals, and tolerance.": (
        "未填写具体数值，不计入水平曲线、总量与耐受性。",
        "未填寫具體數值，不計入濃度曲線、總量與耐受性。",
    ),
    "Scan a medication label to look up the substance": (
        "扫描药品标签以查询对应物质",
        "掃描藥品標籤以查詢對應物質",
    ),
    "Scan a package": ("扫描药品包装", "掃描藥品包裝"),
    "Scan Label": ("扫描标签", "掃描標籤"),
    "Scan or Enter a Code": ("扫描或输入代码", "掃描或輸入代碼"),
    "Scan Package": ("扫描包装", "掃描包裝"),
    "Scan QR Code": ("扫描二维码", "掃描 QR Code"),
    "Scanned from Label": ("从标签识别", "從標籤辨識"),
    "Search entries": ("搜索记录", "搜尋記錄"),
    "Search or scan a label": ("搜索或扫描标签", "搜尋或掃描標籤"),
    "Search stays at the end of the tab bar.": (
        "搜索始终保留在标签栏末端。",
        "搜尋一律保留在分頁列末端。",
    ),
    "See today's med schedule and record a dose from the Home Screen.": (
        "在主屏幕查看今日用药计划并直接记录剂量。",
        "在主畫面查看今日用藥排程並直接記錄劑量。",
    ),
    "See your remaining stock for tracked items.": (
        "查看已追踪项目的剩余库存。",
        "查看已追蹤項目的剩餘庫存。",
    ),
    "Seizures & Nerve Pain": ("癫痫与神经痛", "癲癇與神經痛"),
    "Select one or more. Your journal stays on this device with no account.": (
        "可选择一项或多项。你的日记保留在本设备上，无需账户。",
        "可選擇一項或多項。你的日記保留在本裝置上，無需帳號。",
    ),
    "Send your invite, or add theirs. Nothing is shared until you choose what to share.": (
        "发送你的邀请，或添加对方的邀请。在你选择要共享的内容之前，不会共享任何数据。",
        "傳送你的邀請，或加入對方的邀請。在你選擇要分享的內容之前，不會分享任何資料。",
    ),
    "Sends a follow-up if no dose is logged. Default uses Notification Settings.": (
        "若未记录剂量则发送后续提醒。“默认”使用通知设置中的间隔。",
        "若未記錄劑量則傳送後續提醒。「預設」使用通知設定中的間隔。",
    ),
    "Sends a follow-up reminder if a med isn't logged yet. Adjustable per med.": (
        "若某项用药尚未记录，会发送后续提醒。可按单项用药调整。",
        "若某項用藥尚未記錄，會傳送後續提醒。可依單項用藥調整。",
    ),
    "Sets the new total as a full supply on the supply bar.": (
        "将新总量设为存量条上的满量。",
        "將新總量設為存量條上的滿量。",
    ),
    "Sets the new totals as a full supply on the supply bar.": (
        "将各项新总量设为存量条上的满量。",
        "將各項新總量設為存量條上的滿量。",
    ),
    "Sets the resulting amount as a full supply so the supply bar shows how much remains. Leave off if this is not a full restock.": (
        "将补充后的数量设为满量，以便存量条显示剩余比例。如果不是补满，请关闭此项。",
        "將補充後的數量設為滿量，以便存量條顯示剩餘比例。如果不是補滿，請關閉此項。",
    ),
    "Sharing with %@ ends automatically on %@, the next time Piru opens on this device after that date.": (
        "与“%@”的共享将于 %@ 后本设备下次打开 Piru 时自动结束。",
        "與「%@」的分享將於 %@ 後本裝置下次開啟 Piru 時自動結束。",
    ),
    "Show selected": ("查看已选", "查看已選"),
    "Showing the guide for the classes you logged in the last 48 hours.": (
        "当前显示过去 48 小时内你记录过类别的指南。",
        "目前顯示過去 48 小時內你記錄過類別的指南。",
    ),
    "Shows the selected doses": ("显示已选剂量", "顯示已選劑量"),
    "Significant off-target effect": ("明显脱靶作用", "明顯脫靶作用"),
    "Sildenafil, finasteride, tamsulosin, bladder therapies.": (
        "西地那非、非那雄胺、坦索罗辛、膀胱用药。",
        "西地那非、非那雄胺、坦索羅辛、膀胱用藥。",
    ),
    "Simple": ("精简", "精簡"),
    "Simple focus timer": ("简洁专注计时器", "簡潔專注計時器"),
    "Simple sensory cues (quiet music, soft textures) can help you reorient.": (
        "简单的感官提示（轻柔音乐、柔软触感）有助于重新找回方向感。",
        "簡單的感官提示（輕柔音樂、柔軟觸感）有助於重新找回方向感。",
    ),
    "Sip water and favor electrolytes. With this class, drinking more water is not safer.": (
        "小口饮水并优先选择电解质饮品。对于这一类物质，喝更多水并不更安全。",
        "小口喝水並優先選擇電解質飲品。對於這一類物質，喝更多水並不更安全。",
    ),
    "Sit or lie down to avoid a fall. Fainting, or dizziness with chest pain, is a reason to get help now.": (
        "坐下或躺下以防跌倒。若发生晕厥，或头晕伴随胸痛，请立刻求助。",
        "坐下或躺下以防跌倒。若發生昏厥，或頭暈伴隨胸痛，請立刻求助。",
    ),
    "Skeletal muscle relaxants for spasms and musculoskeletal pain.": (
        "用于肌肉痉挛与骨骼肌疼痛的骨骼肌松弛药。",
        "用於肌肉痙攣與骨骼肌疼痛的骨骼肌鬆弛劑。",
    ),
    "Skin & Topical": ("皮肤与外用药", "皮膚與外用藥"),
    "Skin, Eyes & Urology": ("皮肤、眼科与泌尿", "皮膚、眼科與泌尿"),
    "Skip demanding social plans if you don't have the energy for them.": (
        "精力不足时，跳过耗神的社交安排。",
        "精力不足時，跳過耗神的社交安排。",
    ),
    "Sleep quality may be poor tonight.": ("今晚的睡眠质量可能不佳。", "今晚的睡眠品質可能不佳。"),
    "Slow down. Hydrate, eat, and rest.": (
        "慢下来。补水、进食、休息。",
        "慢下來。補水、進食、休息。",
    ),
    "Solution Calculator": ("溶液计算器", "溶液計算器"),
    "Someone already uses that name.": ("已有其他人使用该名称。", "已有其他人使用該名稱。"),
    "Split At": ("拆分阈值", "拆分閾值"),
    "SSRIs, SNRIs, atypicals, tricyclics, and MAOIs.": (
        "SSRI、SNRI、非典型抗抑郁药、三环类与 MAOI。",
        "SSRI、SNRI、非典型抗憂鬱藥、三環類與 MAOI。",
    ),
    "SSRIs, SNRIs, bupropion, trazodone, tricyclics.": (
        "SSRI、SNRI、安非他酮、曲唑酮、三环类。",
        "SSRI、SNRI、安非他酮、曲唑酮、三環類。",
    ),
    "Star Nest shader, used by the Kaleidoscope skin. Copyright © Pablo Roman Andrioli.": (
        "Star Nest 着色器，用于万花筒皮肤。版权所有 © Pablo Roman Andrioli。",
        "Star Nest 著色器，用於萬花筒皮膚。版權所有 © Pablo Roman Andrioli。",
    ),
    "Starts a Lock Screen Live Activity when a session begins. You can also start one from any session.": (
        "场次开始时自动在锁定屏幕启动实时活动。你也可以从任意场次手动开启。",
        "場次開始時自動在鎖定畫面啟動即時動態。你也可以從任意場次手動開啟。",
    ),
    "Stomach & Digestion": ("胃肠与消化", "腸胃與消化"),
    "Stored in the app on this device and in any device or iCloud backup enabled in your settings. Anyone who can unlock the device can read it.": (
        "存储在本设备的 App 内，以及你设置中启用的设备备份或 iCloud 备份中。任何能解锁本设备的人都能读取。",
        "儲存在本裝置的 App 內，以及你設定中啟用的裝置備份或 iCloud 備份中。任何能解鎖本裝置的人都能讀取。",
    ),
    "Strong tolerance that drops after a break or a change of setting, making a return to a previous dose dangerous.": (
        "耐受性强，但在停用一段时间或更换环境后会明显下降，此时恢复以往剂量会有危险。",
        "耐受性強，但在停用一段時間或更換環境後會明顯下降，此時恢復以往劑量會有危險。",
    ),
    "Substance Catalog": ("物质目录", "物質目錄"),
    "Substance colors, timeline, and charts stay the same.": (
        "物质颜色、时间轴和图表保持不变。",
        "物質顏色、時間軸和圖表保持不變。",
    ),
    "Swallowed THC passes through your liver first, which turns much of it into 11-hydroxy-THC, an active byproduct that reaches the brain more easily and binds the CB1 receptor far more strongly than THC itself. That's why an edible tends to feel stronger, milligram for milligram, than the same amount smoked.": (
        "口服 THC 会先经过肝脏，其中大部分转化为 11-羟基-THC——这种活性代谢物更容易进入大脑，且与 CB1 受体的结合远强于 THC 本身。这就是为什么按毫克计，食用大麻通常比吸食同等剂量感觉更强。",
        "口服 THC 會先經過肝臟，其中大部分轉化為 11-羥基-THC——這種活性代謝物更容易進入大腦，且與 CB1 受體的結合遠強於 THC 本身。這就是為什麼按毫克計，食用大麻通常比吸食同等劑量感覺更強。",
    ),
    "Systemic antibiotics, antivirals, antifungals, and antiparasitics.": (
        "全身用抗生素、抗病毒药、抗真菌药与抗寄生虫药。",
        "全身用抗生素、抗病毒藥、抗黴菌藥與抗寄生蟲藥。",
    ),
    "Tags added to your doses": ("添加到剂量的标签", "加入至劑量的標籤"),
    "Taking more to avoid the crash only delays it.": (
        "为避开药效跌落而补服，只会推迟它的到来。",
        "為避開藥效跌落而補服，只會延後它的到來。",
    ),
    "Taking more to avoid the low mood only delays it.": (
        "为避开情绪低落而补服，只会推迟它的到来。",
        "為避開情緒低落而補服，只會延後它的到來。",
    ),
    "Talk to Someone": ("找人聊聊", "找人聊聊"),
    "Talk to someone you trust instead of isolating yourself.": (
        "与信任的人聊一聊，不要把自己孤立起来。",
        "與信任的人聊一聊，不要把自己孤立起來。",
    ),
    "Tap a substance to add it to your Quick Log favorites.": (
        "轻点物质即可添加到快捷记录收藏。",
        "點一下物質即可加入快捷記錄收藏。",
    ),
    "TestFlight builds no longer include paid skins, so Piru is using the default appearance here. The App Store version includes every skin, and your journal transfers when you switch.": (
        "TestFlight 版本不再包含付费皮肤，因此 Piru 当前使用默认外观。App Store 版包含全部皮肤，切换版本时你的日记会自动迁移。",
        "TestFlight 版本不再包含付費皮膚，因此 Piru 目前使用預設外觀。App Store 版包含全部皮膚，切換版本時你的日記會自動移轉。",
    ),
    "TestFlight builds no longer include paid skins. The App Store version includes every skin, and your journal transfers when you switch.": (
        "TestFlight 版本不再包含付费皮肤。App Store 版包含全部皮肤，切换版本时你的日记会自动迁移。",
        "TestFlight 版本不再包含付費皮膚。App Store 版包含全部皮膚，切換版本時你的日記會自動移轉。",
    ),
    "TestFlight skins didn't transfer": ("TestFlight 皮肤未迁移", "TestFlight 皮膚未移轉"),
    "Testosterone aromatizes to estradiol, so estradiol often rises with testosterone. Because conversion varies by person, Piru plots your measured values rather than modeling it.": (
        "睾酮会芳香化为雌二醇，因此使用睾酮期间雌二醇常会升高。由于转化率因人而异，Piru 仅绘制你的实测数值，而不对其进行建模。",
        "睪固酮會芳香化為雌二醇，因此使用睪固酮期間雌二醇常會升高。由於轉化率因人而異，Piru 僅繪製你的實測數值，而不對其進行建模。",
    ),
    "Testosterone increases red-cell production, so hematocrit is monitored with testosterone (largest rise in the first year). This chart plots your measured values, not a prediction.": (
        "睾酮会促进红细胞生成，因此使用睾酮期间需监测血细胞比容（第一年升幅最大）。此图表仅绘制你的实测数值，并非预测。",
        "睪固酮會促進紅血球生成，因此使用睪固酮期間需監測血球容積比（第一年升幅最大）。此圖表僅繪製你的實測數值，並非預測。",
    ),
    "That passcode is already in use. Choose another.": (
        "该密码已被使用，请另选一个。",
        "該密碼已被使用，請另選一個。",
    ),
    "That total is in the heavy dose range listed in reference sources. Overheating, confusion, or rigid muscles need emergency medical help.": (
        "该总量已处于参考来源列出的大剂量区间。若出现体温过高、意识混乱或肌肉僵直，需要紧急就医。",
        "該總量已處於參考來源列出的大劑量區間。若出現體溫過高、意識混亂或肌肉僵直，需要緊急就醫。",
    ),
    "The 64-character key shown under Show Backup Key on another device. Future Piru backups on this device will use this key.": (
        "另一台设备在“显示备份密钥”下显示的 64 位密钥。本设备之后的 Piru 备份将使用此密钥。",
        "另一部裝置在「顯示備份金鑰」下顯示的 64 個字元金鑰。本裝置之後的 Piru 備份將使用此金鑰。",
    ),
    "The body learns to anticipate a dose": ("身体会学会预判给药", "身體會學會預判給藥"),
    "The brain adapts to repeated doses": ("大脑会适应重复用药", "大腦會適應重複用藥"),
    "The concentration unit these values use. Lower numbers mean the drug acts at lower concentrations.": (
        "这些数值使用的浓度单位。数值越低，表示药物在越低的浓度下就能起效。",
        "這些數值使用的濃度單位。數值越低，表示藥物在越低的濃度下就能起效。",
    ),
    "The file is empty. Export again and wait for the save to finish before importing.": (
        "文件为空。请重新导出，等保存完成后再导入。",
        "檔案為空。請重新匯出，等儲存完成後再匯入。",
    ),
    "The file's map links swap latitude and longitude compared to the column labels.": (
        "文件中的地图链接与列标题的纬度和经度顺序相反。",
        "檔案中的地圖連結與欄標題的緯度和經度順序相反。",
    ),
    "The first matching label is shown. Otherwise, the dock shows “—”.": (
        "显示第一个匹配的标签；若无匹配，底栏显示“—”。",
        "顯示第一個符合的標籤；若無符合項目，底欄顯示「—」。",
    ),
    "The fraction bound to blood proteins. Only the unbound fraction is free to act.": (
        "与血浆蛋白结合的比例。只有未结合的部分能自由发挥作用。",
        "與血漿蛋白結合的比例。只有未結合的部分能自由發揮作用。",
    ),
    "The model estimates ≈%@ %@ of your %@ %@ dose (%@) is still active (~%lld%%).": (
        "模型估算你 %3$@ %4$@ 的剂量（%5$@）中仍有 ≈%1$@ %2$@ 处于活跃状态（约 %6$lld%%）。",
        "模型估算你 %3$@ %4$@ 的劑量（%5$@）中仍有 ≈%1$@ %2$@ 處於活躍狀態（約 %6$lld%%）。",
    ),
    "The other device's response couldn't be verified. Start again with a new code.": (
        "无法验证另一台设备的响应。请用新代码重新开始。",
        "無法驗證另一部裝置的回應。請用新代碼重新開始。",
    ),
    "The server didn't accept the username or password.": (
        "服务器拒绝了该用户名或密码。",
        "伺服器拒絕了該使用者名稱或密碼。",
    ),
    "Their doses are deducted from this stock as well. Only you can change sharing settings or delete this item.": (
        "对方的剂量也会从此库存中扣除。只有你可以更改共享设置或删除此项目。",
        "對方的劑量也會從此庫存中扣除。只有你可以變更分享設定或刪除此項目。",
    ),
    "These references do not set default doses, dose tiers, or calculations. They are not dosing recommendations.": (
        "这些参考不用于设置默认剂量、剂量档位或计算，也不是用药建议。",
        "這些參考不用於設定預設劑量、劑量檔位或計算，也不是用藥建議。",
    ),
    "They scan your invite. Nothing is shared until you choose what to share.": (
        "由对方扫描你的邀请。在你选择要共享的内容之前，不会共享任何数据。",
        "由對方掃描你的邀請。在你選擇要分享的內容之前，不會分享任何資料。",
    ),
    "This backup uses a newer format (v%lld) that this version of Piru can't read. Update Piru to restore it.": (
        "此备份使用了更新的格式（v%lld），当前版本的 Piru 无法读取。请更新 Piru 后再恢复。",
        "此備份使用了更新的格式（v%lld），目前版本的 Piru 無法讀取。請更新 Piru 後再還原。",
    ),
    "This can cause longer-lasting adaptation that takes months to reverse. It occurs only well above everyday or therapeutic doses.": (
        "这可能引起持续更久、需要数月才能逆转的适应，仅在远高于日常或治疗剂量时才会出现。",
        "這可能引起持續更久、需要數月才能逆轉的適應，僅在遠高於日常或治療劑量時才會出現。",
    ),
    "This class can block bladder signals. Not being able to pass urine at all is a reason to get help now rather than waiting for effects to end.": (
        "这类物质可能阻断膀胱信号。如果完全无法排尿，请立刻求助，不要等到药效结束。",
        "這類物質可能阻斷膀胱訊號。如果完全無法排尿，請立刻求助，不要等到藥效結束。",
    ),
    "This day is saved.": ("这一天已保存。", "這一天已儲存。"),
    "This device can't read its device list, so nothing is syncing.": (
        "本设备无法读取设备列表，因此当前没有同步。",
        "本裝置無法讀取裝置清單，因此目前沒有同步。",
    ),
    "This device can't read its sync data, so nothing is syncing.": (
        "本设备无法读取同步数据，因此当前没有同步。",
        "本裝置無法讀取同步資料，因此目前沒有同步。",
    ),
    "This device disconnects from your other devices. Your entries stay on this device. To reconnect, choose the same server on your other devices and connect with a code.": (
        "本设备将与你的其他设备断开连接，现有记录保留在本设备上。如需重新连接，请在其他设备上选择同一台服务器并用代码连接。",
        "本裝置將與你的其他裝置中斷連線，現有記錄保留在本裝置上。如要重新連線，請在其他裝置上選擇同一台伺服器並用代碼連線。",
    ),
    "This device doesn't have the key for this backup yet. iCloud Keychain syncs it from your other devices, or you can enter it in Settings ▸ Devices & Backup ▸ Backup ▸ Backup Key.": (
        "本设备尚未获取此备份的密钥。iCloud 钥匙串会从你的其他设备同步它，你也可以在“设置 ▸ 设备与备份 ▸ 备份 ▸ 备份密钥”中手动输入。",
        "本裝置尚未取得此備份的金鑰。iCloud 鑰匙圈會從你的其他裝置同步它，你也可以在「設定 ▸ 裝置與備份 ▸ 備份 ▸ 備份金鑰」中手動輸入。",
    ),
    "This device reverts to its pre-merge journal and disconnects from your other devices. Entries logged since the merge move to Saved Copies.": (
        "本设备将恢复为合并前的日记，并与你的其他设备断开连接。合并后新增的记录将移至“已保存的副本”。",
        "本裝置將還原為合併前的日記，並與你的其他裝置中斷連線。合併後新增的記錄將移至「已儲存的副本」。",
    ),
    "This device stops syncing with %@. Nothing is deleted. Turn it back on anytime to sync again.": (
        "本设备将停止与“%@”同步，不会删除任何数据。随时重新开启即可继续同步。",
        "本裝置將停止與「%@」同步，不會刪除任何資料。隨時重新開啟即可繼續同步。",
    ),
    "This device was removed from Your Devices. Connect it again in Your Devices.": (
        "本设备已从“你的设备”中移除。请在“你的设备”中重新连接。",
        "本裝置已從「你的裝置」中移除。請在「你的裝置」中重新連線。",
    ),
    "This device's key can't open the existing backup, and backing up here will replace it. To keep its entries, import the file first.": (
        "本设备的密钥无法打开已有备份，备份到这里会将其替换。如需保留其中的记录，请先导入该文件。",
        "本裝置的金鑰無法開啟現有備份，備份到這裡會將其取代。如要保留其中的記錄，請先匯入該檔案。",
    ),
    "This entry has unsaved changes.": ("此记录有未保存的更改。", "此記錄有未儲存的變更。"),
    "This file mixes date formats. The more common format is selected.": (
        "此文件混用了不同日期格式，已默认选用更常见的一种。",
        "此檔案混用了不同日期格式，已預設選用較常見的一種。",
    ),
    "This half-life is out of range. Projections support half-lives from 1 minute to 10 years.": (
        "半衰期超出范围。推算支持 1 分钟至 10 年的半衰期。",
        "半衰期超出範圍。推算支援 1 分鐘至 10 年的半衰期。",
    ),
    "This interval is out of range. Projections support intervals from 1 minute to 1 year.": (
        "间隔超出范围。推算支持 1 分钟至 1 年的给药间隔。",
        "間隔超出範圍。推算支援 1 分鐘至 1 年的給藥間隔。",
    ),
    "This is a different device. Choose a distinct name for this person.": (
        "这是另一台设备。请为这个人取一个易于区分的名称。",
        "這是另一部裝置。請為這個人取一個易於區分的名稱。",
    ),
    "This is an encrypted Piru backup. Import it from Tools ▸ Devices & Backup to enter its passphrase.": (
        "这是一份加密的 Piru 备份。请前往“工具 ▸ 设备与备份”导入以输入口令。",
        "這是一份加密的 Piru 備份。請前往「工具 ▸ 裝置與備份」匯入以輸入通行碼。",
    ),
    "This key opens Piru's encrypted backups. It syncs through iCloud Keychain; keeping your own copy lets you open backups on devices without iCloud Keychain.": (
        "此密钥用于打开 Piru 的加密备份，并通过 iCloud 钥匙串同步；另存一份副本可在没有 iCloud 钥匙串的设备上打开备份。",
        "此金鑰用於開啟 Piru 的加密備份，並透過 iCloud 鑰匙圈同步；另存一份副本可在沒有 iCloud 鑰匙圈的裝置上開啟備份。",
    ),
    "This metabolite (HNK) has minimal activity at the NMDA receptor that ketamine blocks. It is studied for a separate, non-dissociative antidepressant effect.": (
        "这种代谢物（HNK）对氯胺酮阻断的 NMDA 受体几乎没有活性。目前研究聚焦于其独立、非解离性的抗抑郁效应。",
        "這種代謝物（HNK）對愷他命阻斷的 NMDA 受體幾乎沒有活性。目前研究聚焦於其獨立、非解離性的抗憂鬱效應。",
    ),
    "This model estimates hormone levels and never suggests a dose or target. Your lab results fit the model to your measurements, which does not establish accuracy between blood draws.": (
        "此模型仅估算激素水平，从不建议剂量或目标。化验结果会让模型拟合你的实测值，但不代表两次采血之间的估算同样准确。",
        "此模型僅估算荷爾蒙濃度，從不建議劑量或目標。檢驗結果會讓模型擬合你的實測值，但不代表兩次抽血之間的估算同樣準確。",
    ),
    "This photo contains no Piru invite.": (
        "这张照片中没有 Piru 邀请。",
        "這張照片中沒有 Piru 邀請。",
    ),
    "This replaces your current data with the %@ in this copy. Your current journal is saved to Saved Copies first. Restart Piru to load it.": (
        "这将用此副本中的 %@ 替换你的当前数据。当前日记会先保存至“已保存的副本”。请重启 Piru 以加载。",
        "這會用此副本中的 %@ 取代你目前的資料。目前日記會先儲存至「已儲存的副本」。請重新啟動 Piru 以載入。",
    ),
    "This session has run for over %lld hours. Start preparing for sleep: dim the lights, put your phone away, and rest.": (
        "本场次已持续超过 %lld 小时。开始准备入睡吧：调暗灯光、放下手机，好好休息。",
        "本場次已持續超過 %lld 小時。開始準備入睡吧：調暗燈光、放下手機，好好休息。",
    ),
    "This share was created by a newer version of Piru. Update Piru to open it.": (
        "这份分享由更新版本的 Piru 创建。请更新 Piru 后再打开。",
        "這份分享由更新版本的 Piru 建立。請更新 Piru 後再開啟。",
    ),
    "Time after dosing until blood concentration reaches its peak, roughly when effects peak.": (
        "给药后血药浓度达到峰值所需的时间，大致对应效应最强的时刻。",
        "給藥後血中濃度達到峰值所需的時間，大致對應效應最強的時刻。",
    ),
    "Time outdoors, art, or quiet music can help while things settle.": (
        "在状态逐渐平复时，到户外走走、看看艺术或听些轻柔的音乐会有所帮助。",
        "在狀態逐漸平復時，到戶外走走、看看藝術或聽些輕柔的音樂會有所幫助。",
    ),
    "Time to log your dose.": ("该记录你的剂量了。", "該記錄你的劑量了。"),
    "Timed prompts during the session, each opening a timestamped note. Off by default; you choose the times.": (
        "在场次中按设定时间弹出提示，每次打开一条带时间戳的笔记。默认关闭，时间由你决定。",
        "在場次中依設定時間顯示提示，每次開啟一則帶時間戳的筆記。預設關閉，時間由你決定。",
    ),
    "To undo the merge here too, first remove %@ from your devices.": (
        "要在这里也撤销合并，请先从你的设备中移除 %@。",
        "要在這裡也還原合併，請先從你的裝置中移除 %@。",
    ),
    "Tolerance builds with use and recovers over weeks. Recovery after MDMA-type use is slower because it depletes serotonin stores in addition to affecting the receptors.": (
        "耐受会随使用累积，并在数周内恢复。MDMA 类物质后的恢复更慢，因为它除影响受体外，还会耗竭血清素储备。",
        "耐受會隨使用累積，並在數週內恢復。MDMA 類物質後的恢復更慢，因為它除了影響受體外，還會耗竭血清素儲備。",
    ),
    "Tolerance to amphetamine's appetite suppression does not develop unless food is available while the drug is active. This tolerance is an instrumental learned response rather than a change in receptor number (Carlton & Wolgin 1971), so tolerance to one effect can exist while tolerance to another has not started.": (
        "除非在药效期间有食物可得，否则不会形成对苯丙胺抑制食欲作用的耐受。这种耐受属于工具性习得反应，而非受体数量改变（Carlton & Wolgin 1971），因此对某一效应可能已产生耐受，而对另一效应尚未开始。",
        "除非在藥效期間有食物可得，否則不會形成對安非他命抑制食慾作用的耐受。這種耐受屬於工具性習得反應，而非受體數量改變（Carlton & Wolgin 1971），因此對某一效應可能已產生耐受，而對另一效應尚未開始。",
    ),
    "Total in selected range": ("所选范围内的总量", "所選範圍內的總量"),
    "Track prescriptions, supplements, and vitamins on a schedule with optional reminders.": (
        "按计划追踪处方药、补充剂和维生素，并可按需设置提醒。",
        "依排程追蹤處方藥、補充劑和維他命，並可依需要設定提醒。",
    ),
    "Tramadol itself is a weak opioid that also raises serotonin and noradrenaline. Most of the opioid effect comes from this metabolite, and how much your body forms depends on the CYP2D6 gene, so the same dose can produce a strong opioid effect in one person and almost none in another.": (
        "曲马多本身是一种弱阿片类药物，同时升高血清素和去甲肾上腺素。其阿片效应大多来自该代谢物，而体内生成量取决于 CYP2D6 基因，因此同一剂量在某人身上可能产生很强的阿片效应，在另一人身上却几乎没有。",
        "特拉瑪竇本身是一種弱鴉片類藥物，同時升高血清素和正腎上腺素。其鴉片效應大多來自該代謝物，而體內生成量取決於 CYP2D6 基因，因此同一劑量在某人身上可能產生很強的鴉片效應，在另一人身上卻幾乎沒有。",
    ),
    "Tretinoin, salicylic acid, topical steroids.": (
        "维 A 酸、水杨酸、外用类固醇。",
        "維 A 酸、水楊酸、外用類固醇。",
    ),
    "Turn off Journal Sync before changing the server. Your entries stay.": (
        "更换服务器前请先关闭日记同步。你的记录会保留。",
        "更換伺服器前請先關閉日記同步。你的記錄會保留。",
    ),
    "Turn off Journal Sync?": ("要关闭日记同步吗？", "要關閉日記同步嗎？"),
    "Turn On Journal Sync": ("开启日记同步", "開啟日記同步"),
    "Turn this on if locations appear in the wrong region on the map.": (
        "如果地点在地图上显示在错误的区域，请开启此项。",
        "如果地點在地圖上顯示在錯誤的區域，請開啟此項。",
    ),
    "Turns off Journal Sync. This device keeps only the file's entries, and your current journal is saved to Saved Copies first. Your other devices keep theirs, and turning Journal Sync back on syncs their entries back.": (
        "这会关闭日记同步。本设备将仅保留此文件中的记录，你当前的日记会先保存到“已保存的副本”。其他设备保留各自的数据，重新开启日记同步后会将它们的记录同步回来。",
        "這會關閉日記同步。本裝置將僅保留此檔案中的記錄，你目前的日記會先儲存到「已儲存的副本」。其他裝置保留各自的資料，重新開啟日記同步後會將它們的記錄同步回來。",
    ),
    "Two drugs that act on the same receptor share tolerance. Recent LSD blunts the effects of psilocybin mushrooms because both act at 5-HT2A; tolerance also transfers between benzodiazepines and between opioids. That's why tolerance is tracked per receptor here, and why a different drug in the same class can still feel weak.": (
        "作用于同一受体的两种药物会共享耐受。近期使用 LSD 会减弱裸盖菇素蘑菇的效应，因为两者均作用于 5-HT2A；不同苯二氮䓬类之间、不同阿片类之间也会交叉传递耐受。因此这里按受体追踪耐受，同类中的另一种药物用起来也可能变弱。",
        "作用於同一受體的兩種藥物會共享耐受。近期使用 LSD 會減弱裸蓋菇素蘑菇的效應，因為兩者均作用於 5-HT2A；不同苯二氮平類之間、不同鴉片類之間也會交叉傳遞耐受。因此這裡依受體追蹤耐受，同類中的另一種藥物用起來也可能變弱。",
    ),
    "Undoing the merge moves entries logged since the merge to Saved Copies.": (
        "撤销合并后，合并以来新增的记录将移至“已保存的副本”。",
        "還原合併後，合併以來新增的記錄將移至「已儲存的副本」。",
    ),
    "Unit (e.g. mg, mL, µg)": ("单位（如 mg、mL、µg）", "單位（如 mg、mL、µg）"),
    "Unmistakable effect and duration; ordinary activity is possible, though you may prefer not to.": (
        "效应和持续时间清晰无误；仍可进行日常活动，但可能不太想做。",
        "效應和持續時間清晰無誤；仍可進行日常活動，但可能不太想做。",
    ),
    "Up to 4 tabs, plus Search.": ("最多 4 个标签页，另加搜索。", "最多 4 個分頁，另加搜尋。"),
    "Urology & Prostate": ("泌尿与前列腺", "泌尿與攝護腺"),
    "Use standard effect descriptors to tag what you noticed and search for it later.": (
        "使用标准效应描述词标记你注意到的感受，方便日后搜索。",
        "使用標準效應描述詞標記你注意到的感受，方便日後搜尋。",
    ),
    "Username": ("用户名", "使用者名稱"),
    "Uses a separate Piru passcode; your iPad passcode does not unlock Piru.": (
        "使用独立的 Piru 密码；iPad 密码无法解锁 Piru。",
        "使用獨立的 Piru 密碼；iPad 密碼無法解鎖 Piru。",
    ),
    "Uses a separate Piru passcode; your iPhone passcode does not unlock Piru.": (
        "使用独立的 Piru 密码；iPhone 密码无法解锁 Piru。",
        "使用獨立的 Piru 密碼；iPhone 密碼無法解鎖 Piru。",
    ),
    "Uses a separate Piru passcode; your Mac password does not unlock Piru.": (
        "使用独立的 Piru 密码；Mac 密码无法解锁 Piru。",
        "使用獨立的 Piru 密碼；Mac 密碼無法解鎖 Piru。",
    ),
    "Uses the current time if left empty.": ("留空则使用当前时间。", "留空則使用目前時間。"),
    "Uses the substance's usual route if left empty.": (
        "留空则使用该物质的常用途径。",
        "留空則使用該物質的常用途徑。",
    ),
    "Uses the substance's usual unit for the route if left empty.": (
        "留空则使用该物质在此途径下的常用单位。",
        "留空則使用該物質在此途徑下的常用單位。",
    ),
    "Verify dosing and pharmacology figures against the original source.": (
        "请对照原始来源核实剂量与药理学数据。",
        "請對照原始來源核實劑量與藥理學資料。",
    ),
    "Verify the name, strength, and formulation before saving. A scan cannot verify package contents. Not medical advice.": (
        "保存前请核对名称、规格和剂型。扫描无法验证包装内的实际内容物。非医疗建议。",
        "儲存前請核對名稱、規格和劑型。掃描無法驗證包裝內的實際內容物。非醫療建議。",
    ),
    "Vitamins & Supplements": ("维生素与补充剂", "維他命與補充劑"),
    "Vitamins, minerals, amino acids, and plant preparations. Pharmacologically varied, and interactions are often mistakenly assumed to be absent.": (
        "维生素、矿物质、氨基酸与植物制剂。药理差异很大，且人们常误以为不会发生相互作用。",
        "維他命、礦物質、胺基酸與植物製劑。藥理差異很大，且人們常誤以為不會發生交互作用。",
    ),
    "Vitamins, minerals, electrolytes, and over-the-counter supplements.": (
        "维生素、矿物质、电解质与非处方补充剂。",
        "維他命、礦物質、電解質與非處方補充劑。",
    ),
    "What do you want to log?": ("你想记录什么？", "你想記錄什麼？"),
    "What substances in each class share": ("各类别物质的共同特征", "各類別物質的共同特徵"),
    "What they logged around this time shows on the session's graph. Anyone added for a set duration is removed automatically when it expires.": (
        "对方在这段时间前后记录的内容会显示在此场次的图表上。限时加入的成员会在到期后自动移除。",
        "對方在這段時間前後記錄的內容會顯示在此場次的圖表上。限時加入的成員會在到期後自動移除。",
    ),
    "When a drug is taken repeatedly in the same setting and routine, the body learns to trigger compensatory responses before the dose takes effect. This conditioned response contributes to tolerance: the same dose feels weaker partly because the body responds to those cues in advance.": (
        "在相同环境和习惯下反复用药，身体会学会在药物起效前提前启动代偿反应。这种条件反射也是耐受的一部分：同样剂量感觉变弱，部分原因正是身体提前对这些线索作出了反应。",
        "在相同環境和習慣下反覆用藥，身體會學會於藥物起效前提前啟動代償反應。這種條件反射也是耐受的一部分：同樣劑量感覺變弱，部分原因正是身體提前對這些線索作出了反應。",
    ),
    "When multiple sources list a dose or duration, the highest-ranked source is shown first.": (
        "当多个来源均列出剂量或持续时间时，优先显示排名最靠前的来源。",
        "當多個來源均列出劑量或持續時間時，優先顯示排名最靠前的來源。",
    ),
    "When someone logs around the same time as your current session (and nearby, if both entries include a location), the Journal asks whether you were together.": (
        "当有人在你当前场次前后记录（若双方都记录了位置且相距较近）时，日记会询问你们是否在一起。",
        "當有人在你目前場次前後記錄（若雙方都記錄了位置且相距較近）時，日記會詢問你們是否在一起。",
    ),
    "When you stop, that compensatory response continues briefly without the drug to balance it, which is why withdrawal or a comedown often feels like the opposite of the drug's effects (flatness after a stimulant, aches after an opioid).": (
        "停用后，这种代偿反应会在缺少药物平衡的情况下短暂延续，因此戒断或药效回落时的感受往往与药效相反（如兴奋剂后情绪低平、阿片类后身体酸痛）。",
        "停用後，這種代償反應會在缺少藥物平衡的情況下短暫延續，因此戒斷或藥效回落時的感受往往與藥效相反（如興奮劑後情緒低平、鴉片類後身體痠痛）。",
    ),
    "Where a regular dose settles based on your logged schedule": (
        "根据你的记录规律，常规剂量最终稳定在何处",
        "根據你的記錄規律，常規劑量最終穩定在何處",
    ),
    "Where doses fall on each substance's dose scale": (
        "各次剂量落在对应物质剂量标尺上的位置",
        "各次劑量落在對應物質劑量標尺上的位置",
    ),
    "Where each regularly dosed substance settles based on your logged schedule": (
        "根据你的记录规律，每种规律服用物质最终稳定在何处",
        "根據你的記錄規律，每種規律服用物質最終穩定在何處",
    ),
    "Which days and hours had entries": ("哪些日期和时段有记录", "哪些日期和時段有記錄"),
    "wide variation": ("波动较大", "波動較大"),
    "Widgets update at their next refresh.": (
        "小组件会在下次刷新时更新。",
        "小工具會在下次重新整理時更新。",
    ),
    "With repeated use, your brain anticipates the drug and counters its effect, so the same dose does less. That counter-response is tolerance, and it gradually reverses after you stop.": (
        "反复使用后，大脑会预判药物并反向抵消其作用，使相同剂量的效果减弱。这种反向调节就是耐受，停用后会逐渐逆转。",
        "反覆使用後，大腦會預判藥物並反向抵消其作用，使相同劑量的效果減弱。這種反向調節就是耐受，停用後會逐漸逆轉。",
    ),
    "With scheduled doses: settles near %@": (
        "按计划用药：稳定在 %@ 左右",
        "依排程用藥：穩定在 %@ 左右",
    ),
    "With scheduled doses: settles near baseline": (
        "按计划用药：稳定在基线附近",
        "依排程用藥：穩定在基線附近",
    ),
    "With scheduled doses: still falling at the end of the window": (
        "按计划用药：时间窗结束时仍在下降",
        "依排程用藥：時間窗結束時仍在下降",
    ),
    "With scheduled doses: still rising at the end of the window": (
        "按计划用药：时间窗结束时仍在上升",
        "依排程用藥：時間窗結束時仍在上升",
    ),
    "You are in a session together. Take a moment to check how they are doing.": (
        "你们正处于同一个场次中，花一点时间看看对方的状态。",
        "你們正處於同一個場次中，花一點時間看看對方的狀態。",
    ),
    "You can still log this day.": ("这一天仍可补记。", "這一天仍可補記。"),
    "You don't need to make sense of the experience right now. Reflecting on it can wait a few days.": (
        "现在不必急着理清这次体验，等过几天再回想也不迟。",
        "現在不必急著理清這次體驗，等過幾天再回想也不遲。",
    ),
    "You have %lld substances with previous colors. Switch them to class colors, or keep them as they are.": (
        "你有 %lld 种物质仍沿用之前的颜色。可切换为类别颜色，也可保持原样。",
        "你有 %lld 種物質仍沿用之前的顏色。可切換為類別顏色，也可保持原樣。",
    ),
    "You have every wardrobe item.": ("你已拥有全部衣橱单品。", "你已擁有全部衣櫥單品。"),
    "You have no entries logged around that time. Once you log one, ask %@ to send the session again.": (
        "你在那段时间前后还没有记录。记录后再请%@重新发送此场次。",
        "你在那段時間前後還沒有記錄。記錄後再請%@重新傳送此場次。",
    ),
    "Your ALDH2 variant clears acetaldehyde (the first toxic byproduct of alcohol) slowly, so it accumulates. This buildup causes flushing, a racing heart, and nausea. Acetaldehyde is an IARC Group 1 carcinogen, so each drink carries higher long-term throat and esophageal cancer risk for people with alcohol flush. Less alcohol produces less acetaldehyde, and even small amounts clear more slowly than usual.": (
        "你的 ALDH2 变异清除乙醛（酒精代谢的首个毒性副产物）较慢，导致其在体内蓄积，从而引发脸红、心跳加快和恶心。乙醛属于 IARC 1 类致癌物，因此对于喝酒脸红的人，每一杯酒都会带来更高的长期咽喉和食管癌风险。少饮酒就会产生更少的乙醛，即使少量饮酒，清除速度也比常人更慢。",
        "你的 ALDH2 變異清除乙醛（酒精代謝的首個毒性副產物）較慢，導致其在體內蓄積，進而引發臉紅、心跳加快和噁心。乙醛屬於 IARC 1 類致癌物，因此對於喝酒臉紅的人，每一杯酒都會帶來更高的長期咽喉和食道癌風險。少飲酒就會產生更少的乙醛，即使少量飲酒，清除速度也比常人更慢。",
    ),
    "Your body converts %@ into %@, which is also active.": (
        "体内会将 %1$@ 转化为 %2$@，后者同样具有活性。",
        "體內會將 %1$@ 轉化為 %2$@，後者同樣具有活性。",
    ),
    "Your data was restored. Restart Piru to load it.": (
        "你的数据已恢复。请重启 Piru 以加载。",
        "你的資料已還原。請重新啟動 Piru 以載入。",
    ),
    "Your focus session has ended.": ("你的专注时段已结束。", "你的專注時段已結束。"),
    "Your journal has reached the sharing limit.": (
        "你的日记已达到共享人数上限。",
        "你的日記已達到分享人數上限。",
    ),
    "Your journal is in Piru's encrypted backup on this device. It opens once iCloud Keychain syncs the key, or when you enter the key manually.": (
        "你的日记保存在本设备上 Piru 的加密备份中。待 iCloud 钥匙串同步密钥后，或你手动输入密钥后即可打开。",
        "你的日記儲存在本裝置上 Piru 的加密備份中。待 iCloud 鑰匙圈同步金鑰後，或你手動輸入金鑰後即可開啟。",
    ),
    "Your journal is syncing from your other devices.": (
        "你的日记正在从其他设备同步过来。",
        "你的日記正在從其他裝置同步過來。",
    ),
    "Your journal stays in device backups until Piru's encrypted backup can be restored on another device. Sign in to iCloud, or protect the backup with a passphrase.": (
        "在 Piru 的加密备份可以在另一台设备上恢复之前，日记会留在设备备份中。请登录 iCloud，或用口令保护备份。",
        "在 Piru 的加密備份可以在另一部裝置上還原之前，日記會留在裝置備份中。請登入 iCloud，或用通行碼保護備份。",
    ),
    "Your journal syncs between this device and your ^[%lld other device](inflect: true).": (
        "你的日记会在本设备与你的另外 %lld 台设备之间同步。",
        "你的日記會在本裝置與你的另外 %lld 部裝置之間同步。",
    ),
    "Your journal transferred": ("你的日记已迁移", "你的日記已移轉"),
    "Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store, so Piru is using the default appearance for now. Get %@ here and it applies automatically.": (
        "你的日记已迁移。TestFlight 皮肤为免费测试副本，Apple 不会将其迁移至 App Store 版，因此 Piru 暂用默认外观。在此获取“%@”后会自动应用。",
        "你的日記已移轉。TestFlight 皮膚為免費測試副本，Apple 不會將其移轉至 App Store 版，因此 Piru 暫用預設外觀。在此取得「%@」後會自動套用。",
    ),
    "Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store. Get %@ here to keep it permanently.": (
        "你的日记已迁移。TestFlight 皮肤为免费测试副本，Apple 不会将其迁移至 App Store 版。在此获取“%@”即可永久拥有。",
        "你的日記已移轉。TestFlight 皮膚為免費測試副本，Apple 不會將其移轉至 App Store 版。在此取得「%@」即可永久擁有。",
    ),
    "Your journal transferred. TestFlight skins were free test copies, and Apple doesn't transfer them to the App Store. Get them here to keep them permanently.": (
        "你的日记已迁移。TestFlight 皮肤为免费测试副本，Apple 不会将其迁移至 App Store 版。在此获取即可永久拥有。",
        "你的日記已移轉。TestFlight 皮膚為免費測試副本，Apple 不會將其移轉至 App Store 版。在此取得即可永久擁有。",
    ),
    "Your measured testosterone. Testosterone usually falls on estradiol; Piru plots your measured values rather than modeling suppression.": (
        "你实测的睾酮水平。使用雌二醇期间睾酮通常会下降；Piru 仅绘制你的实测数值，而不对抑制过程建模。",
        "你實測的睪固酮濃度。使用雌二醇期間睪固酮通常會下降；Piru 僅繪製你的實測數值，而不對抑制過程建模。",
    ),
    "Your own judgment of how affected you are is unreliable while dissociated.": (
        "处于解离状态时，你对自己受影响程度的判断并不可靠。",
        "處於解離狀態時，你對自己受影響程度的判斷並不可靠。",
    ),
    "~5 half-lives": ("约 5 个半衰期", "約 5 個半衰期"),
    "· %@ standard drinks": ("· %@ 标准杯", "· %@ 標準杯"),
    "≥ common dose": ("≥ 中等剂量", "≥ 中等劑量"),
    "Uses a separate Piru passcode; your phone's screen lock does not unlock Piru.": (
        "使用独立的 Piru 密码；手机的锁屏密码无法解锁 Piru。",
        "使用獨立的 Piru 密碼；手機的螢幕鎖定無法解鎖 Piru。",
    ),
    "%@ isn't in Sharing yet. Accepting this session also adds them so you can share back.": (
        "“%@”还不在“共享”中。接受此场次会同时将其加入，之后你也可以反向共享。",
        "「%@」還不在「共享」中。接受此場次會同時將對方加入，之後你也可以反向分享。",
    ),
    "%@ is already in Sharing.": (
        "“%@”已在“共享”中。",
        "「%@」已在「共享」中。",
    ),
    # Substance Detail v2 & Nervewing field reports
    "· blood peak %@": ("· 血药达峰 %@", "· 血中達峰 %@"),
    "%@ · Reported route": ("%@ · 报告途径", "%@ · 報告途徑"),
    "%@ · Typical dose": ("%@ · 常见剂量", "%@ · 常見劑量"),
    "%@ changes these": ("%@ 会影响这些物质", "%@ 會影響這些物質"),
    "%@ release": ("%@ 释放曲线", "%@ 釋放曲線"),
    "%@ slows": ("%@ 会减缓", "%@ 會減緩"),
    "%@ speeds up": ("%@ 会加速", "%@ 會加速"),
    "%@ stays active (%@ half-life) — drives full washout.": (
        "%1$@ 仍具活性（半衰期 %2$@），决定了完全清除所需时间。",
        "%1$@ 仍具活性（半衰期 %2$@），決定了完全清除所需時間。",
    ),
    "%@ with food": ("%@ 与食物同服", "%@ 與食物同服"),
    "%lld min read": ("阅读约 %lld 分钟", "閱讀約 %lld 分鐘"),
    "%lld wk": ("%lld 周", "%lld 週"),
    "%lld%% absorbed": ("吸收率 %lld%%", "吸收率 %lld%%"),
    "%lld%% peak level": ("峰值浓度 %lld%%", "峰值濃度 %lld%%"),
    "%lldm faster peak": ("达峰快 %lld 分钟", "達峰快 %lld 分鐘"),
    "^[%lld target](inflect: true)": ("%lld 个靶点", "%lld 個靶點"),
    "+%lld%% absorbed": ("吸收增加 +%lld%%", "吸收增加 +%lld%%"),
    "+%lld%% peak level": ("峰值浓度 +%lld%%", "峰值濃度 +%lld%%"),
    "+%lldm slower peak": ("达峰延后 +%lld 分钟", "達峰延後 +%lld 分鐘"),
    "50%% left (%@)": ("剩余 50%%（%@）", "剩餘 50%%（%@）"),
    "ABSORBED INTO BLOOD": ("吸收入血比例", "吸收入血比例"),
    "Activates": ("激活", "活化"),
    "Active drug cleared": ("活性成分基本清除", "活性成分基本清除"),
    "All %lld": ("全部 %lld 种", "全部 %lld 種"),
    "All effects": ("全部效应", "全部效應"),
    "Amplifies": ("增强", "增強"),
    "At %@": ("在 %@ 剂量下", "在 %@ 劑量下"),
    "bleeding": ("出血风险", "出血風險"),
    "Blocks": ("阻断", "阻斷"),
    "blunts roll": ("削弱体验", "削弱體驗"),
    "Boosts level": ("提高浓度", "提高濃度"),
    "Brand Release Timelines": ("品牌剂型释放时间线", "品牌劑型釋放時間線"),
    "Changes Drug Levels": ("改变药物浓度", "改變藥物濃度"),
    "clears %lld%%": ("代谢占比 %lld%%", "代謝占比 %lld%%"),
    "Clears slower with repeated doses (self-blocking enzyme kinetics).": (
        "重复用药会减缓清除速度（自身抑制代谢酶动力学）。",
        "重複用藥會減緩清除速度（自身抑制代謝酶動力學）。",
    ),
    "Combination / co-use": ("合并用药", "合併用藥"),
    "Common Myths": ("常见误区", "常見誤區"),
    "Depends on CYP2D6 genetics — varies sharply between people.": (
        "取决于 CYP2D6 基因型，不同人之间差异很大。",
        "取決於 CYP2D6 基因型，不同人之間差異很大。",
    ),
    "Don't mix": ("不要同用", "不要同用"),
    "DOWNSTREAM EFFECTS": ("下游信号通路", "下游訊號通路"),
    "Excerpt": ("节选", "節選"),
    "Extended tail": ("缓释延展", "緩釋延展"),
    "Field Reports": ("体验报告", "體驗報告"),
    "First-hand psychoactive bioassays and summaries.": (
        "第一手精神活性物质亲身体验记录与摘要。",
        "第一手精神活性物質親身體驗記錄與摘要。",
    ),
    "First-person reports": ("第一人称报告", "第一人稱報告"),
    "Half-life %@": ("半衰期 %@", "半衰期 %@"),
    "Hide lab values": ("隐藏实验数值", "隱藏實驗數值"),
    "Hide study details": ("隐藏研究详情", "隱藏研究詳情"),
    "High personal tolerance noted": ("作者注明个人耐受较高", "作者註明個人耐受較高"),
    "High tolerance": ("高耐受", "高耐受"),
    "How It Works": ("作用原理", "作用原理"),
    "HOW LONG IT STAYS IN YOUR BODY": ("在体内停留多久", "在體內停留多久"),
    "Inactive": ("无活性", "無活性"),
    "Initial kick": ("起效阶段", "起效階段"),
    "kidney": ("肾脏风险", "腎臟風險"),
    "Lowers %@ levels": ("降低 %@ 血药浓度", "降低 %@ 血中濃度"),
    "Mix With Care": ("注意合并使用", "注意合併使用"),
    "Modulates": ("调节", "調節"),
    "Mostly clear": ("基本清除", "基本清除"),
    "Negligible": ("可忽略", "可忽略"),
    "Nervewing · %@ · %lld min read": (
        "Nervewing · %1$@ · 阅读约 %2$lld 分钟",
        "Nervewing · %1$@ · 閱讀約 %2$lld 分鐘",
    ),
    "nervewing.blogspot.com": ("nervewing.blogspot.com", "nervewing.blogspot.com"),
    "Norfluoxetine (8.6d half-life) keeps working ~5–6 wk — which is why MAOIs require a 5-week wait after stopping.": (
        "去甲氟西汀（半衰期 8.6 天）会持续作用约 5–6 周，因此停药后需间隔 5 周才能使用 MAOI。",
        "去甲氟西汀（半衰期 8.6 天）會持續作用約 5–6 週，因此停藥後需間隔 5 週才能使用 MAOI。",
    ),
    "Quiets": ("逆向抑制", "逆向抑制"),
    "Raises %@ levels": ("升高 %@ 血药浓度", "升高 %@ 血中濃度"),
    "Raises their blood levels": ("会升高这些药的血药浓度", "會升高這些藥的血中濃度"),
    "Read full report": ("阅读完整报告", "閱讀完整報告"),
    "Read original on Nervewing": ("在 Nervewing 查看原文", "在 Nervewing 查看原文"),
    "Read source report": ("查看来源报告", "查看來源報告"),
    "Reduces active %@": ("减少活性 %@ 生成", "減少活性 %@ 生成"),
    "Releases": ("促进释放", "促進釋放"),
    "Report Summary": ("报告摘要", "報告摘要"),
    "Reported Effects": ("报告效应", "報告效應"),
    "REPORTED IN POST": ("文中记录剂量", "文中記錄劑量"),
    "serotonin": ("血清素风险", "血清素風險"),
    "Show all %lld reports": ("查看全部 %lld 篇报告", "查看全部 %lld 篇報告"),
    "Show full mechanism": ("展开完整机制", "展開完整機制"),
    "Show lab binding values (nM · species)": (
        "显示实验结合值（nM · 物种）",
        "顯示實驗結合值（nM · 物種）",
    ),
    "Show PK study details": ("显示药动学研究详情", "顯示藥動學研究詳情"),
    "Single-author estimate (n=1), not validated dosing": (
        "单一作者估算（n=1），并非经验证的剂量",
        "單一作者估算（n=1），並非經驗證的劑量",
    ),
    "Single-author estimate (n=1), not validated dosing · co-use noted in timeline": (
        "单一作者估算（n=1），并非经验证剂量 · 时间线含合并用药",
        "單一作者估算（n=1），並非經驗證劑量 · 時間線含合併用藥",
    ),
    "slow CYP2D6": ("CYP2D6 慢代谢", "CYP2D6 慢代謝"),
    "Slows %@": ("减缓 %@", "減緩 %@"),
    "Slows %@ for %@": ("减缓 %1$@ 约 %2$@", "減緩 %1$@ 約 %2$@"),
    "Speeds up %@": ("加速 %@", "加速 %@"),
    "Speeds up %@ for %@": ("加速 %1$@ 约 %2$@", "加速 %1$@ 約 %2$@"),
    "Tap a brand": ("轻点品牌", "輕點品牌"),
    "These change %@": ("这些会影响 %@", "這些會影響 %@"),
    "Tolerance-adjusted author estimate (not naive dosing)": (
        "含作者耐受估算（非无耐受剂量）",
        "含作者耐受估算（非無耐受劑量）",
    ),
    "Tolerance-adjusted author estimate (not naive dosing) · co-use noted in timeline": (
        "含作者耐受估算（非无耐受剂量）· 时间线含合并用药",
        "含作者耐受估算（非無耐受劑量）· 時間線含合併用藥",
    ),
    "typical CYP2D6": ("CYP2D6 正常代谢", "CYP2D6 正常代謝"),
    "Typical dose": ("常见剂量", "常見劑量"),
    "Use with caution": ("谨慎合用", "謹慎合用"),
    "User reports": ("用户报告", "使用者報告"),
    "Usually low risk": ("通常风险较低", "通常風險較低"),
    "WHAT IT TURNS INTO": ("体内代谢产物", "體內代謝產物"),
    "Wait %lld weeks after stopping": ("停药后需等待 %lld 周", "停藥後需等待 %lld 週"),
    "Water & Heat": ("饮水与体温", "飲水與體溫"),
    "Weaker or blunted": ("效果减弱或钝化", "效果減弱或鈍化"),
    "Works less well": ("效果会打折扣", "效果會打折扣"),
    # F250 ANSM BDPM extract date, F224 Buspirone rules, F297 Coffee/Tea presets, F294 Japan starter list
    "base-donnees-publique.medicaments.gouv.fr · Extract %@": (
        "base-donnees-publique.medicaments.gouv.fr · 提取日期 %@",
        "base-donnees-publique.medicaments.gouv.fr · 擷取日期 %@",
    ),
    "French national public medicines database.": (
        "法国国家公共药品数据库。",
        "法國國家公共藥品資料庫。",
    ),
    "Risk of serotonin syndrome and elevated blood pressure. The buspirone label contraindicates combining it with MAOIs (including linezolid and intravenous methylene blue) and requires a 14-day washout.": (
        "存在血清素综合征和血压升高风险。丁螺环酮说明书禁止与 MAOI（包括利奈唑胺和静脉亚甲蓝）联用，并要求 14 天洗脱期。",
        "存在血清素症候群和血壓升高風險。丁螺環酮仿單禁止與 MAOI（包括利奈唑胺和靜脈亞甲藍）併用，並要求 14 天沖洗期。",
    ),
    "Serotonin syndrome risk. Buspirone activates 5-HT1A receptors alongside a serotonin-raising drug, and the buspirone label advises monitoring for serotonin syndrome.": (
        "血清素综合征风险。丁螺环酮与升高血清素的药物同用时会激活 5-HT1A 受体，丁螺环酮说明书建议监测血清素综合征。",
        "血清素症候群風險。丁螺環酮與升高血清素的藥物同用時會活化 5-HT1A 受體，丁螺環酮仿單建議監測血清素症候群。",
    ),
    "Added serotonergic activity. Buspirone is often prescribed with SSRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs.": (
        "血清素活性叠加。丁螺环酮常与 SSRI 联合处方，丁螺环酮说明书建议与其他血清素能药物合用时监测血清素综合征。",
        "血清素活性疊加。丁螺環酮常與 SSRI 聯合處方，丁螺環酮仿單建議與其他血清素能藥物併用時監測血清素症候群。",
    ),
    "Added serotonergic activity. Buspirone is often prescribed with SNRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs.": (
        "血清素活性叠加。丁螺环酮常与 SNRI 联合处方，丁螺环酮说明书建议与其他血清素能药物合用时监测血清素综合征。",
        "血清素活性疊加。丁螺環酮常與 SNRI 聯合處方，丁螺環酮仿單建議與其他血清素能藥物併用時監測血清素症候群。",
    ),
    "Trials found no added motor or cognitive impairment with alcohol. Individual CNS effects can vary, and the buspirone label still advises avoiding alcohol.": (
        "临床试验未发现与酒精同用会增加运动或认知损害。个体中枢神经反应可能不同，丁螺环酮说明书仍建议避免饮酒。",
        "臨床試驗未發現與酒精同用會增加運動或認知損害。個體中樞神經反應可能不同，丁螺環酮仿單仍建議避免飲酒。",
    ),
    "Espresso": ("浓缩咖啡", "濃縮咖啡"),
    "Filter Coffee": ("滴滤咖啡", "濾泡咖啡"),
    "Latte": ("拿铁", "拿鐵"),
    "Cold Brew": ("冷萃咖啡", "冷萃咖啡"),
    "Black Tea": ("红茶", "紅茶"),
    "Green Tea": ("绿茶", "綠茶"),
    "Matcha": ("抹茶", "抹茶"),
    "Common in Japan": ("日本常见药", "日本常見藥"),
    # Tracks A / D / E / F131 integrated localization pass (2026-12-25)
    "Body": ("躯体", "軀體"),
    "Foggy": ("混沌", "混沌"),
    "Exhausted": ("疲惫", "疲憊"),
    "Calm": ("平稳", "平穩"),
    "Strained": ("紧绷", "緊繃"),
    "Wakefulness stays active about %@ after Mood settles.": (
        "在情绪平复后，清醒度仍会持续活跃约 %@。",
        "在情緒平復後，清醒度仍會持續活躍約 %@。",
    ),
    "Modeled respiratory load is elevated across overlapping sedatives or opioids.": (
        "重叠使用的镇静类或阿片类物质使模型呼吸抑制负荷升高。",
        "重疊使用的鎮靜類或阿片類物質使模型呼吸抑制負荷升高。",
    ),
    "Calibrated": ("已校准", "已校準"),
    "Adjusted from %lld prior check-ins.": (
        "已根据此前 %lld 条状态记录进行个体化调整。",
        "已根據此前 %lld 筆狀態記錄進行個體化調整。",
    ),
    "Focus & Fatigue": ("专注与疲劳", "專注與疲勞"),
    "Calibration & Personalization": ("校准与个体化", "校準與個體化"),
    "Mood tracks the gap between extracellular dopamine and a two-speed adapting set-point, weighted by how quickly levels rise, plus serotonin warmth, opioid liking, and 5-HT2A or NMDA mood lift.": (
        "情绪反映细胞外多巴胺与双速适应设定点之间的差值（并按上升速率加权），同时纳入血清素温暖感、阿片愉悦感以及 5-HT2A 或 NMDA 带来的情绪提升。",
        "情緒反映細胞外多巴胺與雙速適應設定點之間的差值（並按上升速率加權），同時納入血清素溫暖感、阿片愉悅感以及 5-HT2A 或 NMDA 帶來的情緒提升。",
    ),
    "As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Mood below baseline before recovering overnight; deeper dips shift toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.": (
        "当多巴胺回落至适应设定点以下时，急性适应与残余清醒度可能将情绪拉低至基线下方，并在夜间逐步恢复；回落越深越偏向红色。阴影带表示不同人群清除率与敏感度差异下常见的 80% 区间。",
        "當多巴胺回落至適應設定點以下時，急性適應與殘餘清醒度可能將情緒拉低至基線下方，並在夜間逐步恢復；回落越深越偏向紅色。陰影帶表示不同人群清除率與敏感度差異下常見的 80% 區間。",
    ),
    "Focus follows prefrontal dopamine and norepinephrine inside an inverted-U optimal window: therapeutic doses sustain Clear or Driven focus, while suprathreshold overstimulation scatters focus and sustained cognitive wear or comedown shifts it into Foggy or Exhausted.": (
        "专注度在前额叶多巴胺与去甲肾上腺素的倒 U 形最佳窗口内变化：治疗剂量可维持“清晰”或“高效”的专注，而超阈值过度刺激会分散注意力，持续认知消耗或下行期则会转向“混沌”或“疲惫”。",
        "專注度在前額葉多巴胺與正腎上腺素的倒 U 形最佳視窗內變化：治療劑量可維持「清晰」或「高效」的專注，而超閾值過度刺激會分散注意力，持續認知消耗或下行期則會轉向「混沌」或「疲憊」。",
    ),
    "Body blends peripheral cardiovascular arousal with lower-threshold central wakefulness on a 0–100% scale (Calm, Active, Elevated, Strained), adjusted for chronic autonomic habituation.": (
        "躯体指标将外周心血管唤醒与较低阈值中枢清醒度融合为 0–100% 刻度（平稳、活跃、偏高、紧绷），并针对慢性自主神经习惯化进行修正。",
        "軀體指標將外周心血管喚醒與較低閾值中樞清醒度融合為 0–100% 刻度（平穩、活躍、偏高、緊繃），並針對慢性自主神經習慣化進行修正。",
    ),
    "Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and a circadian phase aligned to your habitual wake time) against combined autonomic and central wakefulness, adenosine A2A blockade, sedation, and wakefulness-attenuated melatonin.": (
        "入睡窗口将 Borbély 双过程睡眠模型（稳态睡眠压力与按日常醒来时间对齐的昼夜节律相位）与外周及中枢清醒度、腺苷 A2A 阻断、镇静作用以及受清醒度衰减的褪黑素相耦合。",
        "入睡視窗將 Borbély 雙過程睡眠模型（穩態睡眠壓力與按日常醒來時間對齊的晝夜節律相位）與外周及中樞清醒度、腺苷 A2A 阻斷、鎮靜作用以及受清醒度衰減的褪黑素相耦合。",
    ),
    "The model covers 63 CNS substances across stimulants, entactogens, opioids, benzodiazepines, gabapentinoids, GHB, dissociatives, psychedelics, SSRIs, and cardiovascular or sleep adjuncts, with manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Focalin XR, Mydayis, Jornay PM, Wellbutrin XL), 8-channel causal tolerance replay, and optional on-device calibration from your prior check-ins.": (
        "模型覆盖 63 种中枢神经物质，涵盖兴奋剂、共情剂、阿片类、苯二氮䓬类、加巴喷丁类、GHB、解离剂、致幻剂、SSRI 以及心血管和助眠辅助药物；内置原研缓释曲线（Concerta、Adderall XR、Metadate CD、Ritalin LA、Focalin XR、Mydayis、Jornay PM、Wellbutrin XL）、8 通道因果耐受回放，并支持基于过往状态记录的本机个体化校准。",
        "模型涵蓋 63 種中樞神經物質，涵蓋興奮劑、共情劑、阿片類、苯二氮平類、加巴噴丁類、GHB、解離劑、致幻劑、SSRI 以及心血管和助眠輔助藥物；內建原廠緩釋曲線（Concerta、Adderall XR、Metadate CD、Ritalin LA、Focalin XR、Mydayis、Jornay PM、Wellbutrin XL）、8 通道因果耐受回放，並支援基於過往狀態記錄的本機個體化校準。",
    ),
    "These curves illustrate model estimates. They do not measure your mood, focus, body load, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.": (
        "这些曲线仅为模型估算，无法测量你的真实情绪、专注度、躯体负荷、睡眠、受损程度或生理安全。个体代谢和药物组合差异显著。",
        "這些曲線僅為模型估算，無法測量你的真實情緒、專注度、軀體負荷、睡眠、受損程度或生理安全。個體代謝和藥物組合差異顯著。",
    ),
    "Now %@ (%lld%%); expected to peak %@ (%lld%%) about %@ after the first dose": (
        "当前 %1$@（%2$lld%%）；预计在首剂后约 %5$@ 达到峰值 %3$@（%4$lld%%）",
        "目前 %1$@（%2$lld%%）；預計在首劑後約 %5$@ 達到峰值 %3$@（%4$lld%%）",
    ),
    "Now %@ (%lld%%); peaked %@ (%lld%%) about %@ after the first dose": (
        "当前 %1$@（%2$lld%%）；在首剂后约 %5$@ 达到峰值 %3$@（%4$lld%%）",
        "目前 %1$@（%2$lld%%）；在首劑後約 %5$@ 達到峰值 %3$@（%4$lld%%）",
    ),
    "One modeled dose. Mood peaks around hour %lld, while body stimulation delays sleep by about %@.": (
        "单次建模剂量。情绪大约在第 %lld 小时达峰，而躯体刺激使入睡推迟约 %@。",
        "單次建模劑量。情緒大約在第 %lld 小時達峰，而軀體刺激使入睡推遲約 %@。",
    ),
    "Mood tracks the gap above what your brain has adapted to.": (
        "情绪反映高于大脑当前适应水平的差值。",
        "情緒反映高於大腦目前適應水準的差值。",
    ),
    "Effects feel strongest while dopamine is rising. 2 hours after the peak, dopamine is down %@ while Mood is down %@.": (
        "多巴胺上升阶段体感最强。达峰 2 小时后，多巴胺下降 %@，而情绪已下降 %@。",
        "多巴胺上升階段體感最強。達峰 2 小時後，多巴胺下降 %@，而情緒已下降 %@。",
    ),
    "Focus adapts more slowly, declining steadily and outlasting Mood.": (
        "专注度适应更慢，平稳回落，持续时间比情绪更长。",
        "專注度適應更慢，平穩回落，持續時間比情緒更長。",
    ),
    "Body stimulation adapts least of all, staying active about %@ after Mood settles and setting your Sleep Horizon.": (
        "躯体刺激适应最慢，在情绪平复后仍持续活跃约 %@，并决定你的入睡窗口。",
        "軀體刺激適應最慢，在情緒平復後仍持續活躍約 %@，並決定你的入睡視窗。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, the second Mood peak is %@ smaller, and sleep shifts %@ later.": (
        "在第 %lld 小时重复相同剂量：多巴胺再高出 %@，第二次情绪峰值低 %@，入睡推迟 %@。",
        "在第 %lld 小時重複相同劑量：多巴胺再高出 %@，第二次情緒峰值低 %@，入睡推遲 %@。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, Mood rises %@ above the first peak, and sleep shifts %@ later.": (
        "在第 %lld 小时重复相同剂量：多巴胺再高出 %@，情绪高出首次峰值 %@，入睡推迟 %@。",
        "在第 %lld 小時重複相同劑量：多巴胺再高出 %@，情緒高出首次峰值 %@，入睡推遲 %@。",
    ),
    "The same dose again at hour %lld: dopamine climbs %@ higher, Mood matches the first peak, and sleep shifts %@ later.": (
        "在第 %lld 小时重复相同剂量：多巴胺再高出 %@，情绪与首次峰值持平，入睡推迟 %@。",
        "在第 %lld 小時重複相同劑量：多巴胺再高出 %@，情緒與首次峰值持平，入睡推遲 %@。",
    ),
    "7-Day Effects": ("7 天效应", "7 天效應"),
    "Rolling Mood, Focus, Body, and Sleep Horizon across the week": (
        "一周内的滚动情绪、专注、躯体刺激与入睡窗口",
        "一週內的滾動情緒、專注、軀體刺激與入睡視窗",
    ),
    "Log CNS substances to see 7-day rolling Mood, Focus, Body, and Sleep Horizon estimates.": (
        "记录中枢神经物质后，即可查看 7 天滚动的情绪、专注、躯体与入睡窗口估算。",
        "記錄中樞神經物質後，即可查看 7 天滾動的情緒、專注、軀體與入睡視窗估算。",
    ),
    "Nothing Modeled This Week": ("本周暂无可建模记录", "本週暫無可建模記錄"),
    "None of the entries logged over the last 7 days map to a modeled CNS pharmacology profile.": (
        "过去 7 天内记录的条目均未对应已建模的中枢药理参数。",
        "過去 7 天內記錄的條目均未對應已建模的中樞藥理參數。",
    ),
    "Last 7 Days": ("过去 7 天", "過去 7 天"),
    "Rolling tolerance and carryover": ("滚动耐受与跨日结转", "滾動耐受與跨日結轉"),
    "Axis": ("维度", "維度"),
    "Daily Summary": ("每日摘要", "每日摘要"),
    "Peak states and Sleep Horizon shift": ("峰值状态与入睡窗口偏移", "峰值狀態與入睡視窗偏移"),
    "Tolerance %@×": ("耐受 %@×", "耐受 %@×"),
    "Body %@ (%lld%%)": ("躯体 %@（%lld%%）", "軀體 %@（%lld%%）"),
    "On time": ("按时入睡", "按時入睡"),
    "Calibrated from %lld check-ins": ("已根据 %lld 条状态记录校准", "已根據 %lld 筆狀態記錄校準"),
    "Model estimates illustrate rolling pharmacology from your log. Not medical advice.": (
        "模型估算仅反映你记录的连续药理变化，不构成医疗建议。",
        "模型估算僅反映你記錄的連續藥理變化，不構成醫療建議。",
    ),
    "DAT %@×": ("DAT %@×", "DAT %@×"),
    "%@ · %lld%%": ("%@ · %lld%%", "%@ · %lld%%"),
    "Distinct rated days": ("不同的已评分天数", "不同的已評分天數"),
    "Most rated": ("评分最多", "評分最多"),
    'Each comparison runs per substance over distinct rated days, grouping by one factor at a time and counting how often you rated the dose "about right" or more. These describe your entries; they don\'t show that a substance, dose, or timing caused a difference.': (
        "每组对照都按单一物质统计不同的已评分天数，每次只按一个因素分组，统计其中有多少次剂量被评为“和平时差不多”或更强。这些只是在描述你的记录；它们并不说明是某种物质、剂量或时间造成了差异。",
        "每組對照都按單一物質統計不同的已評分天數，每次只按一個因素分組，統計其中有多少次劑量被評為「和平時差不多」或更強。這些只是在描述你的記錄；它們並不說明是某種物質、劑量或時間造成了差異。",
    ),
    "Not enough distinct rated days for one substance yet. Comparisons run per substance and need at least %lld distinct rated days in each group (%lld total for the same substance). With fewer days, one bad week can skew the results.": (
        "单一物质的不同已评分天数还不够。对照按物质分别进行，每组至少需要 %lld 个不同的已评分天数（同一物质共 %lld 天）。天数太少时，一个状态不佳的星期就可能影响结果。",
        "單一物質的不同已評分天數還不夠。對照按物質分別進行，每組至少需要 %lld 個不同的已評分天數（同一物質共 %lld 天）。天數太少時，一個狀態不佳的星期就可能影響結果。",
    ),
    "%lld / %lld rated days for %@": (
        "%3$@：%1$lld / %2$lld 个已评分天数",
        "%3$@：%1$lld / %2$lld 個已評分天數",
    ),
    "%lld rated days for %@": ("%2$@：%1$lld 个已评分天数", "%2$@：%1$lld 個已評分天數"),
    "Darker": ("更暗", "較暗"),
    "Lighter": ("更亮", "較亮"),
    "Softer": ("更柔和", "較柔和"),
    "More vivid": ("更鲜艳", "更鮮豔"),
    "Vividness": ("鲜艳度", "鮮豔度"),
    "Darker to lighter": ("从暗到亮", "從暗到亮"),
    "Softer to more vivid": ("从柔和到鲜艳", "從柔和到鮮豔"),
    "headache": ("头痛", "頭痛"),
    "anxiety": ("焦虑", "焦慮"),
    "sleep": ("睡眠", "睡眠"),
    "pain": ("疼痛", "疼痛"),
    "nausea": ("恶心", "噁心"),
    "mood": ("心情", "心情"),
    "energy": ("精力", "精力"),
    "focus": ("专注", "專注"),
    "relax": ("放松", "放鬆"),
    "appetite": ("食欲", "食慾"),
    "auditory": ("听觉", "聽覺"),
    "cognitive": ("认知", "認知"),
    "emotional": ("情绪", "情緒"),
    "gastrointestinal": ("胃肠道", "胃腸道"),
    "gustatory": ("味觉", "味覺"),
    "interoceptive": ("内感受", "內感受"),
    "motor": ("运动", "運動"),
    "olfactory": ("嗅觉", "嗅覺"),
    "selfhood": ("自我感", "自我感"),
    "sexual": ("性", "性"),
    "social": ("社交", "社交"),
    "somatic": ("躯体", "軀體"),
    "spatial": ("空间", "空間"),
    "spiritual": ("精神体验", "精神體驗"),
    "synesthetic": ("联觉", "聯覺"),
    "tactile": ("触觉", "觸覺"),
    "temporal": ("时间感", "時間感"),
    "vestibular": ("前庭平衡", "前庭平衡"),
    "visual": ("视觉", "視覺"),
    "world-experience": ("世界感知", "世界感知"),
    "visual distortions": ("视觉扭曲", "視覺扭曲"),
    "auditory distortions": ("听觉扭曲", "聽覺扭曲"),
    "olfactory change": ("嗅觉变化", "嗅覺變化"),
    "gustatory change": ("味觉变化", "味覺變化"),
    "synesthetic change": ("联觉变化", "聯覺變化"),
    "vestibular change": ("前庭平衡变化", "前庭平衡變化"),
    "body awareness change": ("身体觉察变化", "身體覺察變化"),
    "body load": ("躯体负荷", "軀體負荷"),
    "motor change": ("运动控制变化", "運動控制變化"),
    "gastrointestinal effects": ("胃肠道反应", "胃腸道反應"),
    "emotional change": ("情绪变化", "情緒變化"),
    "cognitive change": ("认知变化", "認知變化"),
    "time distortion": ("时间感扭曲", "時間感扭曲"),
    "spatial change": ("空间感变化", "空間感變化"),
    "world-experience change": ("现实感与外界感知变化", "現實感與外界感知變化"),
    "selfhood change": ("自我感变化", "自我感變化"),
    "spiritual experience": ("精神体验", "精神體驗"),
    "social change": ("社交感受变化", "社交感受變化"),
    "tactile change": ("触觉变化", "觸覺變化"),
    "sexual change": ("性感受变化", "性感受變化"),
    "sleep disturbance": ("睡眠困扰", "睡眠困擾"),
    "amnesia": ("失忆", "失憶"),
    "anxiety relief": ("焦虑缓解", "焦慮緩解"),
    "awe": ("敬畏感", "敬畏感"),
    "blurred vision": ("视物模糊", "視物模糊"),
    "bruxism": ("磨牙", "磨牙"),
    "calmness": ("平静", "平靜"),
    "complex visual hallucination": ("复杂视幻觉", "複雜視幻覺"),
    "confusion": ("意识模糊", "意識模糊"),
    "constipation": ("便秘", "便秘"),
    "derealization": ("现实解体", "現實解體"),
    "difficulty falling asleep": ("入睡困难", "入睡困難"),
    "dizziness": ("头晕", "頭暈"),
    "drowsiness": ("困倦", "睏倦"),
    "dry mouth": ("口干", "口乾"),
    "dysphoria": ("烦躁不安", "煩躁不安"),
    "ego dissolution": ("自我消融", "自我消融"),
    "emotional warmth": ("情感温暖", "情感溫暖"),
    "empathy enhancement": ("共情增强", "共情增強"),
    "euphoria": ("欣快感", "欣快感"),
    "geometric imagery": ("几何图案视觉", "幾何圖案視覺"),
    "impaired balance": ("平衡受损", "平衡受損"),
    "incoordination": ("动作不协调", "動作不協調"),
    "increased appetite": ("食欲增加", "食慾增加"),
    "increased focus": ("专注度提升", "專注度提升"),
    "irritability": ("易怒", "易怒"),
    "itching": ("瘙痒", "搔癢"),
    "jaw tension": ("下颌紧绷", "下頷緊繃"),
    "loss of appetite": ("食欲减退", "食慾減退"),
    "memory impairment": ("记忆受损", "記憶受損"),
    "motivation enhancement": ("动力增强", "動力增強"),
    "muscle relaxation": ("肌肉放松", "肌肉放鬆"),
    "muscle tension": ("肌肉紧张", "肌肉緊張"),
    "nystagmus": ("眼球震颤", "眼球震顫"),
    "pain relief": ("疼痛缓解", "疼痛緩解"),
    "palpitations": ("心悸", "心悸"),
    "paranoia": ("偏执疑虑", "偏執疑慮"),
    "physical comfort": ("身体舒适", "身體舒適"),
    "restlessness": ("坐立不安", "坐立不安"),
    "sedation": ("镇静", "鎮靜"),
    "social openness": ("社交敞开", "社交敞開"),
    "talkativeness": ("健谈", "健談"),
    "temperature fluctuation": ("体感忽冷忽热", "體感忽冷忽熱"),
    "time dilation": ("时间拉长", "時間拉長"),
    "tremor": ("震颤", "震顫"),
    "urinary retention": ("排尿困难", "排尿困難"),
    "vomiting": ("呕吐", "嘔吐"),
    "warmth": ("温暖感", "溫暖感"),
    "≈%@h": ("≈%@小时", "≈%@小時"),
    "%@–%@h": ("%1$@–%2$@小时", "%1$@–%2$@小時"),
    "≈%@m": ("≈%@分钟", "≈%@分鐘"),
    "%@–%@m": ("%1$@–%2$@分钟", "%1$@–%2$@分鐘"),
    "%@d": ("%@ 天", "%@ 天"),
    "%@ wk": ("%@ 周", "%@ 週"),
    "Common in %@": ("%@ 常见药", "%@ 常見藥"),
    "Read the barcode or label on the box": ("扫描药盒上的条形码或标签", "掃描藥盒上的條碼或標籤"),
    "Scan Package for Strength": ("扫描包装识别规格", "掃描包裝識別規格"),
    "Reads heart rate, blood pressure, and weight from Apple Health.": (
        "从 Apple 健康读取心率、血压和体重。",
        "從 Apple 健康讀取心率、血壓和體重。",
    ),
    "Shows acetaldehyde buildup on alcohol entries.": (
        "在饮酒记录上显示乙醛蓄积情况。",
        "在飲酒記錄上顯示乙醛蓄積情況。",
    ),
    "Pharmacy": ("药房专售", "藥局專售"),
    "Rx · Controlled": ("处方 · 管制", "處方 · 管制"),
    "Schedule %@": ("%@ 类管制", "%@ 類管制"),
    "Prescription only (POM)": ("仅限处方药（POM）", "僅限處方藥（POM）"),
    "Controlled prescription (POM)": ("管制处方药（POM）", "管制處方藥（POM）"),
    "Pharmacy medicine (P)": ("药房限定药（P）", "藥局限定藥（P）"),
    "General sales list (GSL)": ("一般零售药（GSL）", "一般零售藥（GSL）"),
    "Pharmacy / Prescription (P / POM)": (
        "药房销售 / 处方（P / POM）",
        "藥局販售 / 處方（P / POM）",
    ),
    "Over-the-counter (OTC)": ("非处方药（OTC）", "非處方藥（OTC）"),
    "Prescription only (Rx)": ("仅限处方药（Rx）", "僅限處方藥（Rx）"),
    "Pharmacy only": ("仅限药房销售", "僅限藥局販售"),
    "Controlled prescription": ("管制处方药", "管制處方藥"),
    "Controlled / Unapproved": ("管制 / 未获批", "管制 / 未核准"),
    "Approved medicine": ("已获批药品", "已核准藥品"),
    "Regulatory source": ("监管数据来源", "監管資料來源"),
    "Medication Abroad": ("境外查药", "境外查藥"),
    "Find local brand names and Rx/OTC status abroad": (
        "查找境外当地商品名及处方/非处方状态",
        "查詢境外當地商品名及處方/非處方狀態",
    ),
    "Search by active ingredient or a brand name from home.": (
        "按有效成分或本国常用商品名搜索。",
        "依有效成分或本國常用商品名搜尋。",
    ),
    "Home Region": ("所在地区", "所在地區"),
    "Destination": ("目的地", "目的地"),
    "Swap Countries": ("互换国家/地区", "互換國家/地區"),
    "Countries": ("国家/地区", "國家/地區"),
    "Local generic name: %@": ("当地通用名：%@", "當地學名：%@"),
    "WHO ATC: %@": ("WHO ATC：%@", "WHO ATC：%@"),
    "Active Ingredient": ("有效成分", "有效成分"),
    "Home": ("本国", "本國"),
    "Dispensing Status": ("处方/销售状态", "處方/販售狀態"),
    "No regulatory status indexed for this country.": (
        "暂未收录该国家/地区的监管状态。",
        "暫未收錄該國家/地區的監管狀態。",
    ),
    "No local brand names indexed for %@.": (
        "暂未收录 %@ 的当地商品名。",
        "暫未收錄 %@ 的當地商品名。",
    ),
    "Ask a pharmacist for the active ingredient: %@.": (
        "可向药剂师询问有效成分：%@。",
        "可向藥師詢問有效成分：%@。",
    ),
    "Brands in %@": ("%@ 当地商品名", "%@ 當地商品名"),
    "At home: %@": ("本国常见名：%@", "本國常見名：%@"),
    "Common Medications": ("常用药品", "常用藥品"),
    "Your Meds & Common": ("我的用药与常用药", "我的用藥與常用藥"),
    "Reference listing — check local customs and embassy rules before traveling; not legal or medical advice.": (
        "仅供参考——出行前请核实当地海关与使领馆规定；不构成法律或医疗建议。",
        "僅供參考——出行前請核實當地海關與使領館規定；不構成法律或醫療建議。",
    ),
    "Catalog snapshot: %@": ("目录快照：%@", "目錄快照：%@"),
    "^[%lld duplicate dose](inflect: true) already in journal": (
        "%lld 条重复剂量已在日志中",
        "%lld 筆重複劑量已在日誌中",
    ),
    "^[%lld entry](inflect: true) skipped (missing substance or invalid dose)": (
        "跳过 %lld 条记录（缺少物质名称或剂量无效）",
        "略過 %lld 筆記錄（缺少物質名稱或劑量無效）",
    ),
    "No new entries imported. ^[%lld duplicate dose](inflect: true) already in your journal.": (
        "未导入新记录。日志中已有 %lld 条重复剂量。",
        "未匯入新記錄。日誌中已有 %lld 筆重複劑量。",
    ),
    "No valid entries found. ^[%lld entry](inflect: true) skipped.": (
        "未找到有效记录。已跳过 %lld 条记录。",
        "找不到有效記錄。已略過 %lld 筆記錄。",
    ),
    "No new entries found in this file.": ("此文件中未找到新记录。", "此檔案中找不到新記錄。"),
    "^[%lld dose](inflect: true) across ^[%lld substance](inflect: true)": (
        "%1$lld 条剂量，涉及 %2$lld 种物质",
        "%1$lld 筆劑量，涉及 %2$lld 種物質",
    ),
    "^[%lld scheduled med](inflect: true)": ("%lld 项定时用药", "%lld 項定時用藥"),
    "Imported %@.": ("已导入：%@。", "已匯入：%@。"),
    "Date range: %@.": ("日期范围：%@。", "日期範圍：%@。"),
    "Skipped: %@.": ("已跳过：%@。", "已略過：%@。"),
    "Bearable": ("Bearable", "Bearable"),
    "Open Bearable, then go to Settings ▸ Export Data": (
        "打开 Bearable，前往 Settings ▸ Export Data",
        "開啟 Bearable，前往 Settings ▸ Export Data",
    ),
    "Choose CSV export and save the file": ("选择导出 CSV 并保存文件", "選擇匯出 CSV 並儲存檔案"),
    "Choose the saved file below to map its columns": (
        "在下方选择已保存的文件并匹配列",
        "在下方選擇已儲存的檔案並對應欄位",
    ),
    "Connect Apple Health directly to read body weight, heart rate, and blood pressure on sessions": (
        "直接连接 Apple 健康，在场次中读取体重、心率和血压",
        "直接連接 Apple 健康，在場次中讀取體重、心率和血壓",
    ),
    "Medication history exported from another app as CSV can also be picked below": (
        "也可以在下方选择从其他应用导出的 CSV 用药记录",
        "也可以在下方選擇從其他 App 匯出的 CSV 用藥記錄",
    ),
    "Tap Export… and save the file": ("轻点“导出…”并保存文件", "點一下「匯出…」並儲存檔案"),
    "CSV or TSV spreadsheets from Bearable, Excel, Numbers, or Google Sheets (you'll map columns next)": (
        "来自 Bearable、Excel、Numbers 或 Google 表格的 CSV / TSV 文件（下一步可匹配列）",
        "來自 Bearable、Excel、Numbers 或 Google 試算表的 CSV / TSV 檔案（下一步可對應欄位）",
    ),
    "Look for a file like “%@” in Recents.": (
        "在“最近项目”中查找类似“%@”的文件。",
        "在「最近項目」中尋找類似「%@」的檔案。",
    ),
    "Choose CSV File Instead": ("改为选择 CSV 文件", "改為選擇 CSV 檔案"),
    "Doses Imported": ("已导入剂量", "已匯入劑量"),
    "Scheduled Meds": ("定时用药", "定時用藥"),
    "Date Range": ("日期范围", "日期範圍"),
    "A Piru file, PsychonautWiki, Bearable CSV, or encrypted backup": (
        "Piru 文件、PsychonautWiki、Bearable CSV 或加密备份",
        "Piru 檔案、PsychonautWiki、Bearable CSV 或加密備份",
    ),
    "Supports Piru JSON, encrypted .piruenc backups, PsychonautWiki Journal, PsyLog, DrugsPRO, and CSV/TSV spreadsheets.": (
        "支持 Piru JSON、加密的 .piruenc 备份、PsychonautWiki Journal、PsyLog、DrugsPRO 以及 CSV/TSV 表格。",
        "支援 Piru JSON、加密的 .piruenc 備份、PsychonautWiki Journal、PsyLog、DrugsPRO 以及 CSV/TSV 試算表。",
    ),
    "How to Export From Another App": ("如何从其他应用导出", "如何從其他 App 匯出"),
    "Example filename: %@": ("文件名示例：%@", "檔名範例：%@"),
    "Combine substances taken together": ("合并一起服用的物质", "合併一起服用的物質"),
    "Add or remove your own substances": ("添加或删除自定义物质", "新增或刪除自訂物質"),
    "Modeled tolerance & recovery": ("模型推算耐受与恢复", "模型推算耐受與恢復"),
    "Piru on Android, Mac, and iPhone": (
        "在 Android、Mac 和 iPhone 上使用 Piru",
        "在 Android、Mac 和 iPhone 上使用 Piru",
    ),
    "Show body-load curves on the timeline": (
        "在时间轴上显示体内负荷曲线",
        "在時間軸上顯示體內負荷曲線",
    ),
    "Create a combination product in Add a Med to log multi-ingredient pills or stacks in one tap.": (
        "在“添加用药”中创建复方组合，轻点一次即可记录多成分药片或搭配。",
        "在「新增用藥」中建立複方組合，點一下即可記錄多成分藥錠或搭配。",
    ),
    "Create custom substances from Quick Log search or with +, and swipe left on any row in Custom Substances to delete it.": (
        "可在快捷记录搜索中或点击 + 创建自定义物质；在“自定义物质”中左滑任意一行即可删除。",
        "可在快捷記錄搜尋中或點選 + 建立自訂物質；在「自訂物質」中向左滑動任一列即可刪除。",
    ),
    "You've logged this on multiple days. View estimated receptor adaptation and recovery in Insights ▸ Modeled Tolerance.": (
        "你已在多天记录过此物质。前往“洞察 ▸ 模型推算耐受”查看推算的受体适应与恢复曲线。",
        "你已在多天記錄過此物質。前往「洞察 ▸ 模型推算耐受」查看推算的受體適應與恢復曲線。",
    ),
    "Download Android or Mac builds and check the latest release anytime at piruapp.com.": (
        "随时前往 piruapp.com 下载 Android 或 Mac 版本并查看最新发布。",
        "隨時前往 piruapp.com 下載 Android 或 Mac 版本並查看最新發佈。",
    ),
    "Open View Options (the filter menu) in Timeline view to draw modeled body-load curves beside each dose.": (
        "在时间轴视图中打开“显示选项”（筛选菜单），即可在每条剂量旁绘制推算的体内负荷曲线。",
        "在時間軸檢視中開啟「顯示選項」（篩選選單），即可在每筆劑量旁繪製推算的體內負荷曲線。",
    ),
    "Open Tolerance": ("打开耐受分析", "開啟耐受分析"),
    "Open piruapp.com": ("打开 piruapp.com", "開啟 piruapp.com"),
    "Turn On Curves": ("开启曲线", "開啟曲線"),
    "Dismiss tip": ("关闭提示", "關閉提示"),
    # Batch 1A + Batch 3A/3B
    "· %@ units": ("· %@ 酒精单位", "· %@ 酒精單位"),
    "ethanol · ≈ %@ units": ("乙醇 · ≈ %@ 酒精单位", "乙醇 · ≈ %@ 酒精單位"),
    "≈ %@ units of alcohol": ("≈ %@ 酒精单位", "≈ %@ 酒精單位"),
    "≈ %@ g · ≈ %@ units": ("≈ %1$@ g · ≈ %2$@ 酒精单位", "≈ %1$@ g · ≈ %2$@ 酒精單位"),
    "Pin %@": ("置顶 %@", "釘選 %@"),
    "Unpin %@": ("取消置顶 %@", "取消釘選 %@"),
    "Pin for Quick Access": ("置顶以便快速查看", "釘選以快速存取"),
    "Unpin": ("取消置顶", "取消釘選"),
    "Adds to interaction check": ("添加到相互作用检查", "加入交互作用檢查"),
    "Removes from interaction check": ("从相互作用检查中移除", "從交互作用檢查中移除"),
    "Muted Interaction Warnings": ("已静音的相互作用提醒", "已靜音的交互作用提醒"),
    "No Muted Warnings": ("没有已静音的提醒", "沒有已靜音的提醒"),
    "Pairs you silence from a My Meds interaction warning appear here so you can turn them back on.": (
        "你在“我的用药”相互作用提醒中静音的组合会显示在这里，方便随时重新开启。",
        "你在「我的用藥」交互作用提醒中靜音的組合會顯示在這裡，方便隨時重新開啟。",
    ),
    "Muted pairs are skipped in My Meds interaction warnings. Tools ▸ Interactions always shows every known interaction.": (
        "已静音的组合不会在“我的用药”相互作用提醒中弹出。“工具 ▸ 相互作用”仍会显示所有已知相互作用。",
        "已靜音的組合不會在「我的用藥」交互作用提醒中彈出。「工具 ▸ 交互作用」仍會顯示所有已知交互作用。",
    ),
    "Muted pairs only hide My Meds warnings. You can still inspect them in Interactions or unmute them in Settings.": (
        "静音组合仅隐藏“我的用药”中的提醒。你仍可在“相互作用”中查看，或在“设置”中取消静音。",
        "靜音組合僅隱藏「我的用藥」中的提醒。你仍可在「交互作用」中查看，或在「設定」中取消靜音。",
    ),
    "Don't warn again for this pair": ("不再提醒这组搭配", "不再提醒這組搭配"),
    "Won't warn again for this pair": ("将不再提醒这组搭配", "將不再提醒這組搭配"),
    "Don't warn again for %@ and %@": ("不再提醒 %@ 与 %@", "不再提醒 %@ 與 %@"),
    "Muted warnings for %@ and %@": ("已静音 %@ 与 %@ 的提醒", "已靜音 %@ 與 %@ 的提醒"),
    "Unmute": ("取消静音", "取消靜音"),
    "Unmute All": ("全部取消静音", "全部取消靜音"),
    "Diluent volume": ("稀释液体积", "稀釋液體積"),
    "Drug Checking": ("物质检测服务", "物質檢測服務"),
    "Drug Checking: %@": ("物质检测：%@", "物質檢測：%@"),
    "Independent testing services can identify what is in a sample. Check each service's site for current hours and submission rules.": (
        "独立检测机构可分析样本中的实际成分。请前往各机构网站查看当前开放时间与送检规则。",
        "獨立檢測機構可分析樣本中的實際成分。請前往各機構網站查看目前開放時間與送檢規則。",
    ),
    "No local testing service is listed for your region. These directories and mail-in labs cover other regions.": (
        "暂未收录你所在地区的本地检测服务。以下目录与邮寄实验室覆盖其他地区。",
        "暫未收錄你所在地區的本地檢測服務。以下目錄與郵寄實驗室涵蓋其他地區。",
    ),
    "Free, anonymous postal sample testing across the UK (Public Health Wales)": (
        "覆盖全英的免费匿名邮寄样本检测（威尔士公共卫生局）",
        "涵蓋全英的免費匿名郵寄樣本檢測（威爾斯公共衛生局）",
    ),
    "UK charity running event and city-center drug checking and alerts": (
        "在活动现场与市中心提供物质检测和预警的英国公益组织",
        "在活動現場與市中心提供物質檢測與預警的英國公益組織",
    ),
    "Public-health lab analysis by mail via partner programs and public sample results": (
        "通过合作项目提供邮寄公共卫生实验室分析并公开样本结果",
        "透過合作計畫提供郵寄公共衛生實驗室分析並公開樣本結果",
    ),
    "Reagent test kits, fentanyl strips, and testing guides across the US": (
        "全美范围的试剂检测包、芬太尼试纸及检测指南",
        "全美範圍的試劑檢測包、芬太尼試紙與檢測指南",
    ),
    "Free community FTIR testing in Vancouver and by mail across Canada": (
        "温哥华免费社区 FTIR 检测及全加拿大邮寄检测",
        "溫哥華免費社群 FTIR 檢測與全加拿大郵寄檢測",
    ),
    "Free, confidential walk-in drug checking in Canberra (ACT)": (
        "堪培拉（ACT）免费保密免预约检测服务",
        "坎培拉（ACT）免費保密免預約檢測服務",
    ),
    "Free, confidential fixed-site (Melbourne) and festival testing in Victoria": (
        "维多利亚州免费保密固定点（墨尔本）与音乐节检测",
        "維多利亞州免費保密固定點（墨爾本）與音樂節檢測",
    ),
    "Free, publicly funded clinics and event drug checking across New Zealand": (
        "新西兰各地政府资助的免费诊所与活动现场检测",
        "紐西蘭各地政府資助的免費診所與活動現場檢測",
    ),
    "Confidential substance analysis service across Spain": (
        "覆盖西班牙的保密物质分析服务",
        "涵蓋西班牙的保密物質分析服務",
    ),
    "Free, anonymous lab testing in Vienna (drop-off centers, pharmacies, and events)": (
        "维也纳免费匿名实验室检测（投递点、药房与活动现场）",
        "維也納免費匿名實驗室檢測（投遞點、藥局與活動現場）",
    ),
    "Free, anonymous drug checking in Zurich and mobile services across Switzerland": (
        "苏黎世免费匿名检测及全瑞士流动检测服务",
        "蘇黎世免費匿名檢測及全瑞士流動檢測服務",
    ),
    "Anonymous national lab testing network across the Netherlands": (
        "覆盖全荷兰的匿名国家级实验室检测网络",
        "涵蓋全荷蘭的匿名國家級實驗室檢測網絡",
    ),
    "Free, anonymous national drug-checking network across France": (
        "覆盖全法国的免费匿名国家检测网络",
        "涵蓋全法國的免費匿名國家檢測網絡",
    ),
    "Free, anonymous substance testing and counseling in Berlin": (
        "柏林免费匿名物质检测与咨询服务",
        "柏林免費匿名物質檢測與諮詢服務",
    ),
    "Anonymous drug checking (TRIP) and drop-in support in Brussels": (
        "布鲁塞尔匿名物质检测（TRIP）及现场支持服务",
        "布魯塞爾匿名物質檢測（TRIP）與現場支援服務",
    ),
    "Drug checking and event support in Portugal": (
        "葡萄牙物质检测与活动现场支持服务",
        "葡萄牙物質檢測與活動現場支援服務",
    ),
    "Directory of European drug-checking services and alerts": (
        "欧洲物质检测机构目录与预警",
        "歐洲物質檢測機構目錄與預警",
    ),
    "International mail-in lab sample analysis (paid service)": (
        "国际邮寄实验室样本分析（收费服务）",
        "國際郵寄實驗室樣本分析（付費服務）",
    ),
    "Search Settings": ("搜索设置", "搜尋設定"),
    "Skins & Appearance": ("主题与外观", "主題與外觀"),
    "Community": ("社区", "社群"),
    "App display language and widgets": ("应用显示语言与小组件", "App 顯示語言與小工具"),
    "Pharmacology depth on substance pages and Tolerance": (
        "物质页面与耐受性中的药理学详略程度",
        "物質頁面與耐受性中的藥理學詳略程度",
    ),
    "Switch between Full catalog and Medical mode": (
        "在完整目录与医疗模式之间切换",
        "在完整目錄與醫療模式之間切換",
    ),
    "Show substances by their English names": ("按英文名称显示物质", "以英文名稱顯示物質"),
    "Theme, light or dark mode, skins, and decorations": (
        "主题、浅色或深色模式、皮肤与装饰",
        "主題、淺色或深色模式、外觀與裝飾",
    ),
    "People added from their own devices and shared sessions": (
        "通过各自设备添加的联系人与共享会话",
        "透過各自裝置加入的聯絡人與共享工作階段",
    ),
    "Local profiles and people sharing journals": (
        "本地档案与共享日志的联系人",
        "本地檔案與共享日誌的聯絡人",
    ),
    "Reminders, follow-ups, phase alerts, Live Activity, and quiet hours": (
        "提醒、后续确认、阶段通知、实时活动与免打扰时段",
        "提醒、後續確認、階段通知、即時動態與勿擾時段",
    ),
    "Unmute recurring My Meds interaction warning pairs": (
        "管理已静音的“我的用药”相互作用提醒组合",
        "管理已靜音的「我的用藥」交互作用提醒組合",
    ),
    "Day start hour, entry times, timeline curves, hidden classes, and adherence": (
        "每日起始时间、记录时间、时间轴曲线、隐藏分类与服药依从性",
        "每日起始時間、記錄時間、時間軸曲線、隱藏分類與服藥依從性",
    ),
    "App Lock, passcode, biometrics, Decoy Journal, and hidden details": (
        "应用锁、密码、生物识别、伪装日志与隐藏详情",
        "App 鎖、密碼、生物辨識、偽裝日誌與隱藏詳情",
    ),
    "iCloud backup, sync, export, import, saved copies, and delete data": (
        "iCloud 备份、同步、导出、导入、本地副本与清除数据",
        "iCloud 備份、同步、匯出、匯入、本地副本與清除資料",
    ),
    "Reorder, hide, add, or rename tabs in the tab bar": (
        "调整底部标签栏的顺序、隐藏、添加或重命名标签",
        "調整底部標籤列的順序、隱藏、新增或重新命名標籤",
    ),
    "Body weight, Apple Health, heart data, grapefruit, and alcohol flush": (
        "体重、Apple 健康、心率数据、西柚与酒精脸红反应",
        "體重、Apple 健康、心率資料、葡萄柚與酒精臉紅反應",
    ),
    "Rank substance data sources and browse the bundled database": (
        "调整物质数据源优先级并浏览内置数据库",
        "調整物質資料來源優先順序並瀏覽內建資料庫",
    ),
    "Discord, GitHub, and feedback links": (
        "Discord、GitHub 与反馈链接",
        "Discord、GitHub 與意見回饋連結",
    ),
    "Disclaimer, data sources, open-source licenses, and privacy": (
        "免责声明、数据来源、开源许可与隐私政策",
        "免責聲明、資料來源、開源授權與隱私權",
    ),
    "Topical": ("外用", "外用"),
    "pump": ("泵", "壓"),
    "pumps": ("泵", "壓"),
    "scoop": ("勺", "匙"),
    "scoops": ("勺", "匙"),
    "pen": ("笔", "筆"),
    "pens": ("笔", "筆"),
    "click": ("格", "格"),
    "clicks": ("格", "格"),
    "Grams (g)": ("克 (g)", "克 (g)"),
    "Milligrams (mg)": ("毫克 (mg)", "毫克 (mg)"),
    "Pumps": ("泵", "壓"),
    "Drops": ("滴", "滴"),
    "Scoops": ("勺", "匙"),
    "per g": ("每克", "每克"),
    "per mg": ("每毫克", "每毫克"),
    "per pump": ("每泵", "每壓"),
    "per drop": ("每滴", "每滴"),
    "per scoop": ("每勺", "每匙"),
    "Amount per g": ("每克的用量", "每克的用量"),
    "Amount per mg": ("每毫克的用量", "每毫克的用量"),
    "Amount per pump": ("每泵的用量", "每壓的用量"),
    "Amount per drop": ("每滴的用量", "每滴的用量"),
    "Amount per scoop": ("每勺的用量", "每匙的用量"),
    "%lld pump": ("%lld 泵", "%lld 壓"),
    "%lld pumps": ("%lld 泵", "%lld 壓"),
    "%lld drop": ("%lld 滴", "%lld 滴"),
    "%lld drops": ("%lld 滴", "%lld 滴"),
    "%lld scoop": ("%lld 勺", "%lld 匙"),
    "%lld scoops": ("%lld 勺", "%lld 匙"),
    "Each component's amount is per %@, and logging it asks for the weight you took.": (
        "各成分的用量为每 %@ 含量，记录时会询问你使用的重量。",
        "各成分的用量為每 %@ 含量，記錄時會詢問你使用的重量。",
    ),
    "Lower amount": ("减少用量", "減少用量"),
    "Raise amount": ("增加用量", "增加用量"),
    "%lld pen": ("%lld 支笔", "%lld 支筆"),
    "%lld pens": ("%lld 支笔", "%lld 支筆"),
    "Fewer pens": ("减少支数", "減少支數"),
    "More pens": ("增加支数", "增加支數"),
    "about weekly": ("约每周", "約每週"),
    "%@ pen": ("%@ 支笔", "%@ 支筆"),
    "%@ pens": ("%@ 支笔", "%@ 支筆"),
    "Modeled clearance ~%@": ("估算代谢完成时间 ~%@", "估算代謝完成時間 ~%@"),
    "By glass or g": ("按杯或克", "按杯或克"),
    "Hide From Timelines": ("从时间线中隐藏", "從時間線中隱藏"),
    "Keeps chosen substances off timeline curves while leaving their entries in the Journal.": (
        "将所选物质从时间线曲线中隐藏，但仍保留日记中的记录。",
        "將所選物質從時間線曲線中隱藏，但仍保留日記中的記錄。",
    ),
    "In Your Journal": ("日记中已有", "日記中已有"),
    "No Logged Substances": ("暂无已记录物质", "暫無已記錄物質"),
    "Search above to choose substances to hide from timeline curves.": (
        "在上方搜索并选择要从时间线曲线中隐藏的物质。",
        "在上方搜尋並選擇要從時間線曲線中隱藏的物質。",
    ),
    "Entries stay visible in your Journal, Search, and Insights. Only their timeline curves are hidden.": (
        "记录仍会在日记、搜索和洞察中显示，仅隐藏其时间线曲线。",
        "記錄仍會在日記、搜尋和洞察中顯示，僅隱藏其時間線曲線。",
    ),
    "Morning check-in": ("早间回顾", "早間回顧"),
    "How did yesterday go?": ("昨天感觉怎么样？", "昨天感覺怎麼樣？"),
    "Alarm": ("闹钟", "鬧鐘"),
    "Alarm on": ("闹钟已开启", "鬧鐘已開啟"),
    "Rings an alarm at each time, even in Silent or Focus mode.": (
        "到点响铃，即使处于静音或专注模式也会响起。",
        "到點響鈴，即使處於靜音或專注模式也會響起。",
    ),
    "Alarms are turned off in Settings. Piru will send a regular notification instead.": (
        "系统设置中已关闭闹钟权限，Piru 将改发普通通知。",
        "系統設定中已關閉鬧鐘權限，Piru 將改發一般通知。",
    ),
    "Since a device left or was removed, devices on your Apple Account aren't added automatically. Turn this back on to let them join this journal again.": (
        "由于有设备退出或被移除，你 Apple 账户上的设备不再自动添加。重新开启后，它们即可再次加入这本日记。",
        "由於有裝置退出或被移除，你 Apple 帳號上的裝置不再自動加入。重新開啟後，它們即可再次加入這本日記。",
    ),
    "Entries, medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies.": (
        "两边都有的记录、用药、库存和快捷项会出现两次。每台设备都会在已保存的副本中保留一份之前的副本。",
        "兩邊都有的記錄、用藥、庫存和快捷項目會出現兩次。每部裝置都會在已儲存的副本中保留一份之前的副本。",
    ),
    "Log Medication": ("记录用药", "記錄用藥"),
    "Logs the medication dose from an alarm.": (
        "从闹钟记录本次用药剂量。",
        "從鬧鐘記錄本次用藥劑量。",
    ),
    "Alarm ID": ("闹钟 ID", "鬧鐘 ID"),
    "Slot Minutes": ("时段分钟数", "時段分鐘數"),
    "Profile ID": ("档案 ID", "檔案 ID"),
    "Marks today's medication reminder skipped.": (
        "将今天的用药提醒标记为已跳过。",
        "將今天的用藥提醒標記為已略過。",
    ),
    "Skip Target": ("跳过目标", "略過目標"),
    "Stop Alarm": ("停止闹钟", "停止鬧鐘"),
    "Snooze": ("稍后提醒", "稍後提醒"),
    "Snoozed": ("稍后再响", "稍後再響"),
    "Alarm Sound": ("闹钟铃声", "鬧鐘鈴聲"),
    "For meds with Alarm turned on.": ("用于开启了闹钟的用药。", "用於開啟了鬧鐘的用藥。"),
    "Chime": ("钟声", "鐘聲"),
    "Marimba": ("马林巴琴", "馬林巴琴"),
    "Glass": ("玻璃", "玻璃"),
    "Sunrise": ("日出", "日出"),
    "Tap a sound to hear it. Default is the iPhone’s own alarm sound, which only plays when an alarm rings.": (
        "轻点铃声即可试听。“默认”是 iPhone 自带的闹钟铃声，只有闹钟响起时才会播放。",
        "點一下鈴聲即可試聽。「預設」是 iPhone 內建的鬧鐘鈴聲，只有鬧鐘響起時才會播放。",
    ),
    "Stops the ringing medication alarm.": ("停止正在响铃的用药闹钟。", "停止正在響鈴的用藥鬧鐘。"),
    "With active %@, total reaches heavy range (~%@)": (
        "加上体内残留的 %1$@，总量达到高剂量区间（~%2$@）",
        "加上體內殘留的 %1$@，總量達到高劑量區間（~%2$@）",
    ),
    "est. %@ active · heavy ≥ %@": (
        "估算残留 %1$@ · 高剂量 ≥ %2$@",
        "估算殘留 %1$@ · 高劑量 ≥ %2$@",
    ),
    "Warn on Milder Active Interactions": ("提示较轻的体内相互作用", "提示較輕的體內交互作用"),
    "Also flags unsafe and caution interactions against active doses in the Quick Log tray.": (
        "在快速记录托盘中同时标记与体内残留剂量之间的不安全及需谨慎相互作用。",
        "在快速記錄托盤中同時標記與體內殘留劑量之間的不安全及需謹慎交互作用。",
    ),
    "1 ingredient": ("1 种成分", "1 種成分"),
    "%lld ingredients": ("%lld 种成分", "%lld 種成分"),
    "Expands ingredients": ("展开成分", "展開成分"),
    "Collapses ingredients": ("收起成分", "收合成分"),
    "Logs the dose without a numeric amount.": (
        "不填具体数值记录本次剂量。",
        "不填具體數值記錄本次劑量。",
    ),
    "Saved without a numeric dose. Draws a dotted timing curve; excluded from body load, totals, and tolerance.": (
        "未记录具体剂量数值。将绘制虚线时间曲线；不计入体内负荷、总计和耐受性。",
        "未記錄具體劑量數值。將繪製虛線時間曲線；不計入體內負荷、總計和耐受性。",
    ),
    "Logs the dose with no number. Draws a dotted timing curve; excluded from body load, totals, and tolerance.": (
        "不带数值记录剂量。将绘制虚线时间曲线；不计入体内负荷、总计和耐受性。",
        "不帶數值記錄劑量。將繪製虛線時間曲線；不計入體內負荷、總計和耐受性。",
    ),
    "Adjusts between a little and a lot": ("在少量与大量之间调节", "在少量與大量之間調整"),
    "Peak %@ · Tmax %@": ("峰值 %1$@ · 达峰 %2$@", "峰值 %1$@ · 達峰 %2$@"),
    "Peak at %@, %@ after dose": ("峰值在 %1$@，用药后 %2$@", "峰值在 %1$@，用藥後 %2$@"),
    "Blood level": ("血药水平", "血藥濃度"),
    "Felt effect": ("体感效应", "體感效應"),
    "Effect curve": ("效应曲线", "效應曲線"),
    "Shows felt effect curve overlay": ("显示体感效应曲线叠加", "顯示體感效應曲線疊加"),
    "Hides felt effect curve overlay": ("隐藏体感效应曲线叠加", "隱藏體感效應曲線疊加"),
    "Prodrug Conversion": ("前药转化", "前藥轉化"),
    "%lld%% converted": ("已转化 %lld%%", "已轉化 %lld%%"),
    "Converted": ("已转化", "已轉化"),
    "Converted · Peak ~%@": ("已转化 · 峰值约 %@", "已轉化 · 峰值約 %@"),
    "Prodrug conversion curve for %@ to %@": (
        "%1$@ 转化为 %2$@ 的前药转化曲线",
        "%1$@ 轉化為 %2$@ 的前藥轉化曲線",
    ),
    "%@ half-life %@, %@ half-life %@": (
        "%1$@ 半衰期 %2$@，%3$@ 半衰期 %4$@",
        "%1$@ 半衰期 %2$@，%3$@ 半衰期 %4$@",
    ),
    "Intermediate": ("中间代谢型", "中間代謝型"),
    "Rapid": ("快代谢型", "快代謝型"),
    "Ultrarapid": ("超快代谢型", "超快代謝型"),
    "Not set": ("未设置", "未設定"),
    "Metabolizer status highlights matching pharmacogenetic notes on substance pages. Modeled curves remain unchanged.": (
        "代谢型状态会在物质页面高亮匹配的药物基因组学说明。模型曲线保持不变。",
        "代謝型狀態會在物質頁面高亮顯示相符的藥物基因體學說明。模型曲線保持不變。",
    ),
    "Matches your %@ status: %@": ("匹配你的 %1$@ 状态：%2$@", "符合你的 %1$@ 狀態：%2$@"),
    "Reference highlight only — modeled curves remain unchanged.": (
        "仅作参考高亮提示——模型曲线保持不变。",
        "僅作參考高亮提示——模型曲線保持不變。",
    ),
    "Energy Drink": ("能量饮料", "能量飲料"),
    "Large Energy Drink": ("大罐能量饮料", "大罐能量飲料"),
    "Cola": ("可乐", "可樂"),
    "Usual bedtime": ("通常入睡时间", "平常入睡時間"),
    "Use default (%@)": ("使用默认（%@）", "使用預設（%@）"),
    "Used to estimate caffeine remaining at bedtime.": (
        "用于估算睡前体内残留的咖啡因。",
        "用於估算睡前體內殘留的咖啡因。",
    ),
    "Bedtime Caffeine": ("睡前咖啡因", "睡前咖啡因"),
    "Bedtime %@": ("睡前 %@", "睡前 %@"),
    "Adjust bedtime": ("调整入睡时间", "調整入睡時間"),
    "Estimated at %@": ("预计在 %@", "預計在 %@"),
    "%lld%% of %@ mg": ("占 %2$@ mg 的 %1$lld%%", "佔 %2$@ mg 的 %1$lld%%"),
    "Estimated %lld mg of caffeine remaining at bedtime, %@": (
        "预计睡前（%2$@）残留咖啡因约 %1$lld mg",
        "預計睡前（%2$@）殘留咖啡因約 %1$lld mg",
    ),
    "< 50 mg": ("< 50 mg", "< 50 mg"),
    "< 25 mg": ("< 25 mg", "< 25 mg"),
    "Already below": ("已低于", "已低於"),
    "Estimate from caffeine's ~%@ modeled half-life. Individual clearance varies.": (
        "基于咖啡因约 %@ 的模型半衰期估算，个体代谢速度存在差异。",
        "依據咖啡因約 %@ 的模型半衰期估算，個體代謝速度存在差異。",
    ),
    "Undo Skip": ("撤销跳过", "復原略過"),
    "Fixed Times": ("固定时间", "固定時間"),
    "Time Window": ("时间窗口", "時間區間"),
    "Window Start": ("窗口开始", "區間開始"),
    "Opens at": ("开始于", "開始於"),
    "Take by": ("最晚服用", "最晚服用"),
    "Before Cutoff": ("截止前提醒", "截止前提醒"),
    "1 hour": ("1 小时", "1 小時"),
    "2 hours": ("2 小时", "2 小時"),
    "Window opens at %@": ("窗口将于 %@ 开启", "區間將於 %@ 開始"),
    "Take by %@": ("最晚 %@", "最晚 %@"),
    "Take %1$@: %2$@ by %3$@.": ("服用 %1$@：%2$@，最晚 %3$@。", "服用 %1$@：%2$@，最晚 %3$@。"),
    "Take %1$@: %2$@ by %3$@. Next: %4$@.": (
        "服用 %1$@：%2$@，最晚 %3$@。下次：%4$@。",
        "服用 %1$@：%2$@，最晚 %3$@。下次：%4$@。",
    ),
    "Window start must be before the cutoff time.": (
        "窗口开始时间必须早于截止时间。",
        "區間開始時間必須早於截止時間。",
    ),
    "Marked missed after %@, still loggable if taken late.": (
        "超过 %@ 将标记为漏服，晚服时仍可记录。",
        "超過 %@ 將標記為漏服，晚服時仍可記錄。",
    ),
    "Reminds at %@ only if not yet logged.": (
        "仅在尚未记录时于 %@ 提醒。",
        "僅在尚未記錄時於 %@ 提醒。",
    ),
    "Rings an alarm at %@ only if not yet logged.": (
        "仅在尚未记录时于 %@ 响铃提醒。",
        "僅在尚未記錄時於 %@ 響鈴提醒。",
    ),
    "Alarms are turned off in Settings. Piru will send a regular notification at %@ if not yet logged.": (
        "系统设置中已关闭闹钟权限。如尚未记录，Piru 将在 %@ 发送普通通知。",
        "系統設定中已關閉鬧鐘權限。如尚未記錄，Piru 將在 %@ 發送一般通知。",
    ),
    "Every N hours": ("每隔数小时", "每隔數小時"),
    "Every %lld hours": ("每 %lld 小时", "每 %lld 小時"),
    "Shift next dose from last taken": ("按上次服用时间顺延下次", "依上次服用時間順延下次"),
    "Starting Time": ("起始时间", "起始時間"),
    "First dose": ("首次时间", "首次時間"),
    "Shifts from last dose": ("按上次顺延", "依上次順延"),
    "Repeats every %lld hours.": ("每 %lld 小时重复一次。", "每 %lld 小時重複一次。"),
    "Taking a dose late shifts the next due time and reminder forward from when you logged it.": (
        "晚服时，下次应服时间和提醒会从实际记录时间向后顺延。",
        "晚服時，下次應服時間和提醒會從實際記錄時間向後順延。",
    ),
    "Routes": ("给药途径", "給藥途徑"),
    "Add Route": ("添加途径", "新增途徑"),
    "Clear Route Override": ("清除途径覆盖", "清除途徑覆蓋"),
    "Remove Route": ("移除途径", "移除途徑"),
    "Select a route to personalize its dose ranges and duration. A dot marks routes with custom values.": (
        "选择途径以自定义其剂量区间和持续时间。圆点标记已有自定义值的途径。",
        "選擇途徑以自訂其劑量區間和持續時間。圓點標記已有自訂值的途徑。",
    ),
    "Interaction Classes": ("相互作用类别", "交互作用類別"),
    "From Category": ("跟随分类", "跟隨分類"),
    "Override Classes": ("覆盖类别", "覆蓋類別"),
    "Uses the substance's category to check for drug interactions.": (
        "使用该物质的分类来检查药物相互作用。",
        "使用該物質的分類來檢查藥物交互作用。",
    ),
    "Selected classes replace the category fallback when checking interactions.": (
        "检查相互作用时，所选类别将替代默认分类。",
        "檢查交互作用時，所選類別將替代預設分類。",
    ),
    "Alpha-2 Agonist": ("α₂ 受体激动剂", "α₂ 受體促效劑"),
    "Barbiturate": ("巴比妥类", "巴比妥類"),
    "Beta-Blocker": ("β 受体阻滞剂", "β 受體阻斷劑"),
    "MAOI": ("单胺氧化酶抑制剂（MAOI）", "單胺氧化酶抑制劑（MAOI）"),
    "Nitrate / Nitrite": ("硝酸酯 / 亚硝酸酯", "硝酸酯 / 亞硝酸酯"),
    "PDE5 Inhibitor": ("PDE5 抑制剂", "PDE5 抑制劑"),
    "QT-Prolonging": ("延长 QT 间期", "延長 QT 間期"),
    "SNRI": ("SNRI", "SNRI"),
    "SSRI": ("SSRI", "SSRI"),
    "Serotonergic": ("5-羟色胺能", "血清素能"),
    "TCA": ("三环类抗抑郁药（TCA）", "三環類抗憂鬱藥（TCA）"),
    "Packs": ("盒/包数", "盒/包數"),
    "Per pack": ("每盒/包数量", "每盒/包數量"),
    "pack": ("盒", "盒"),
    "packs": ("盒", "盒"),
    "Saves this pack size on the item for future restocks.": (
        "将此包装规格保存到该项目中，方便下次补货。",
        "將此包裝規格儲存至該項目中，方便下次補貨。",
    ),
    "Optional strength distinguishes multiple strengths of the same substance and converts mg doses.": (
        "可选规格用于区分同一物质的不同剂量规格，并换算毫克剂量。",
        "可選規格用於區分同一物質的不同劑量規格，並換算毫克劑量。",
    ),
    "Changing On hand logs a correction. Setting Full supply, Single dose, Alert below, Pack size, or Strength to 0 disables it.": (
        "更改现有库存会记录一次校准。将满库存、单次剂量、低库存提醒、包装规格或规格设为 0 即表示停用。",
        "更改現有庫存會記錄一次校準。將滿庫存、單次劑量、低庫存提醒、包裝規格或規格設為 0 即表示停用。",
    ),
    "Take %@: %@ by %@.": ("服用 %1$@：%2$@，最晚 %3$@。", "服用 %1$@：%2$@，最晚 %3$@。"),
    "Take %@: %@ by %@. Next: %@.": (
        "服用 %1$@：%2$@，最晚 %3$@。下次：%4$@。",
        "服用 %1$@：%2$@，最晚 %3$@。下次：%4$@。",
    ),
    "Show more": ("展开", "展開"),
    "Piru, PsychonautWiki Journal, CSV, or encrypted backup": (
        "Piru、PsychonautWiki Journal、CSV 或加密备份",
        "Piru、PsychonautWiki Journal、CSV 或加密備份",
    ),
    "For importing into PsychonautWiki Journal": (
        "用于导入 PsychonautWiki Journal",
        "用於匯入 PsychonautWiki Journal",
    ),
    "Piru, PsychonautWiki Journal, PsyLog, CSV, or encrypted backup": (
        "Piru、PsychonautWiki Journal、PsyLog、CSV 或加密备份",
        "Piru、PsychonautWiki Journal、PsyLog、CSV 或加密備份",
    ),
    "Anticholinergic: diphenhydramine, datura, scopolamine.": (
        "抗胆碱能：苯海拉明、曼陀罗、东莨菪碱。",
        "抗膽鹼能：苯海拉明、曼陀羅、東莨菪鹼。",
    ),
    "Bind the α2δ subunit of voltage-gated calcium channels, reducing excitatory transmitter release. Gabapentin and pregabalin do not bind GABA receptors despite their names; phenibut also activates GABA-B.": (
        "结合电压门控钙通道的 α2δ 亚基，减少兴奋性递质释放。加巴喷丁和普瑞巴林尽管名称如此，但并不结合 GABA 受体；菲尼布特还会激活 GABA-B。",
        "結合電壓閘控鈣通道的 α2δ 次單元，減少興奮性遞質釋放。加巴噴丁和普瑞巴林儘管名稱如此，但並不結合 GABA 受體；菲尼布特還會活化 GABA-B。",
    ),
    "Show English substance names in lists and titles. Search finds both.": (
        "在列表和标题中显示物质的英文名称。两种名称都能搜索到。",
        "在列表和標題中顯示物質的英文名稱。兩種名稱都能搜尋到。",
    ),
    "Hidden entries stay in Search, exports, and Insights. Usage excludes supplements, Quiet Med doses, and classes hidden here.": (
        "隐藏的记录仍会保留在搜索、导出和洞察中。“使用情况”不统计补剂、静默药物剂量以及此处隐藏的类别。",
        "隱藏的紀錄仍會保留在搜尋、匯出和洞察中。「使用情況」不統計保健品、靜默藥物劑量以及此處隱藏的類別。",
    ),
    "Piru on Discord": ("Piru Discord 社区", "Piru Discord 社群"),
    "Report bugs, suggest features, or compare notes with other users.": (
        "反馈问题、提出建议，或与其他用户交流使用体验。",
        "回報問題、提出建議，或與其他使用者交流使用體驗。",
    ),
    "Overlays heart rate and blood pressure on session timelines. If blood pressure is missing, enable it in **Settings ▸ Health ▸ Piru**.": (
        "在场次时间线上叠加显示心率和血压。如果缺少血压数据，请在 **设置 ▸ 健康 ▸ Piru** 中开启。",
        "在場次時間軸上疊加顯示心率和血壓。如果缺少血壓資料，請在 **設定 ▸ 健康 ▸ Piru** 中開啟。",
    ),
    "Usual wake time": ("日常起床时间", "日常起床時間"),
    "Use defaults (%@ / %@)": ("使用默认值（%@ / %@）", "使用預設值（%@ / %@）"),
    "Used for Sleep Horizon and bedtime caffeine.": (
        "用于睡眠地平线和睡前咖啡因估算。",
        "用於睡眠地平線和睡前咖啡因估算。",
    ),
    "Estimated from Apple Health sleep history. Used for Sleep Horizon and bedtime caffeine.": (
        "根据 Apple 健康睡眠记录估算。用于睡眠地平线和睡前咖啡因估算。",
        "根據 Apple 健康睡眠紀錄估算。用於睡眠地平線和睡前咖啡因估算。",
    ),
    "Shows your body weight, heart rate, blood pressure, workouts, and sleep from Health alongside your journal. Change what Piru can see in the Health app's settings.": (
        "把“健康”中的体重、心率、血压、锻炼和睡眠与你的日记并排显示。可在“健康”App 的设置中更改 Piru 能看到的内容。",
        "把「健康」中的體重、心率、血壓、體能訓練和睡眠與你的日記並排顯示。可在「健康」App 的設定中更改 Piru 能看到的內容。",
    ),
    "Calibrated from check-ins, Apple Health heart rate, and sleep": (
        "已根据状态记录、Apple 健康心率和睡眠校准",
        "已根據狀態記錄、Apple 健康心率和睡眠校準",
    ),
    "Calibrated from check-ins and Apple Health heart rate": (
        "已根据状态记录和 Apple 健康心率校准",
        "已根據狀態記錄和 Apple 健康心率校準",
    ),
    "Calibrated from check-ins and Apple Health sleep": (
        "已根据状态记录和 Apple 健康睡眠校准",
        "已根據狀態記錄和 Apple 健康睡眠校準",
    ),
    "Calibrated from Apple Health heart rate and sleep": (
        "已根据 Apple 健康心率和睡眠校准",
        "已根據 Apple 健康心率和睡眠校準",
    ),
    "Calibrated from Apple Health heart rate": (
        "已根据 Apple 健康心率校准",
        "已根據 Apple 健康心率校準",
    ),
    "Calibrated from Apple Health sleep": (
        "已根据 Apple 健康睡眠校准",
        "已根據 Apple 健康睡眠校準",
    ),
    "Adjusted from prior check-ins, Apple Health heart rate, and sleep.": (
        "已根据此前状态记录、Apple 健康心率和睡眠进行个体化调整。",
        "已根據此前狀態記錄、Apple 健康心率和睡眠進行個體化調整。",
    ),
    "Adjusted from prior check-ins and Apple Health heart rate.": (
        "已根据此前状态记录和 Apple 健康心率进行个体化调整。",
        "已根據此前狀態記錄和 Apple 健康心率進行個體化調整。",
    ),
    "Adjusted from prior check-ins and Apple Health sleep.": (
        "已根据此前状态记录和 Apple 健康睡眠进行个体化调整。",
        "已根據此前狀態記錄和 Apple 健康睡眠進行個體化調整。",
    ),
    "Adjusted from Apple Health heart rate and sleep.": (
        "已根据 Apple 健康心率和睡眠进行个体化调整。",
        "已根據 Apple 健康心率和睡眠進行個體化調整。",
    ),
    "Adjusted from Apple Health heart rate.": (
        "已根据 Apple 健康心率进行个体化调整。",
        "已根據 Apple 健康心率進行個體化調整。",
    ),
    "Adjusted from Apple Health sleep.": (
        "已根据 Apple 健康睡眠进行个体化调整。",
        "已根據 Apple 健康睡眠進行個體化調整。",
    ),
    "The model covers 63 CNS substances across stimulants, entactogens, opioids, benzodiazepines, gabapentinoids, GHB, dissociatives, psychedelics, SSRIs, and cardiovascular or sleep adjuncts, with manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Focalin XR, Mydayis, Jornay PM, Wellbutrin XL), 8-channel causal tolerance replay, and optional on-device calibration from your prior check-ins and Apple Health heart rate and sleep.": (
        "模型覆盖 63 种中枢神经物质，涵盖兴奋剂、共情剂、阿片类、苯二氮䓬类、加巴喷丁类、GHB、解离剂、致幻剂、SSRI 以及心血管和助眠辅助药物；内置原研缓释曲线（Concerta、Adderall XR、Metadate CD、Ritalin LA、Focalin XR、Mydayis、Jornay PM、Wellbutrin XL）、8 通道因果耐受回放，并支持基于过往状态记录及 Apple 健康心率和睡眠数据的本机个体化校准。",
        "模型涵蓋 63 種中樞神經物質，涵蓋興奮劑、共情劑、阿片類、苯二氮平類、加巴噴丁類、GHB、解離劑、致幻劑、SSRI 以及心血管和助眠輔助藥物；內建原廠緩釋曲線（Concerta、Adderall XR、Metadate CD、Ritalin LA、Focalin XR、Mydayis、Jornay PM、Wellbutrin XL）、8 通道因果耐受回放，並支援基於過往狀態記錄及 Apple 健康心率和睡眠資料的本機個體化校準。",
    ),
    # QA Waves 1-3
    "%@ %lld": (
        "%1$@ %2$lld",
        "%1$@ %2$lld",
    ),
    "%@, %@ details": (
        "%1$@，%2$@ 详情",
        "%1$@，%2$@ 詳情",
    ),
    "%lld of %lld taken · %lld skipped": (
        "已服 %1$lld/%2$lld · 已跳过 %3$lld",
        "已服 %1$lld/%2$lld · 已略過 %3$lld",
    ),
    "%lld of %lld taken, %lld skipped": (
        "已服 %1$lld/%2$lld，已跳过 %3$lld",
        "已服 %1$lld/%2$lld，已略過 %3$lld",
    ),
    "1 med due": (
        "1 项待服",
        "1 項待服",
    ),
    "Add Entry": (
        "添加记录",
        "新增紀錄",
    ),
    "Add question": (
        "添加问题",
        "新增問題",
    ),
    "Alarms aren't available on this device. Piru will send a regular notification at %@ if not yet logged.": (
        "此设备不支持闹钟功能。如果届时尚未记录，Piru 将在 %@ 发送常规通知。",
        "此裝置不支援鬧鐘功能。如果屆時尚未紀錄，Piru 將在 %@ 傳送一般通知。",
    ),
    "Alarms aren't available on this device. Piru will send a regular notification instead.": (
        "此设备不支持闹钟功能。Piru 将改为发送常规通知。",
        "此裝置不支援鬧鐘功能。Piru 將改為傳送一般通知。",
    ),
    "Count × dose": (
        "数量 × 单次剂量",
        "數量 × 單次劑量",
    ),
    "Delete this appointment?": (
        "删除这次就诊预约？",
        "刪除這次就診預約？",
    ),
    "Diary note": (
        "日记备注",
        "日記備註",
    ),
    "Display as": (
        "显示名称",
        "顯示名稱",
    ),
    "e.g. mg, mL, µg": (
        "例如 mg、mL、µg",
        "例如 mg、mL、µg",
    ),
    "Last appointment with": (
        "上次就诊对象",
        "上次就診對象",
    ),
    "Lists under Supplements, hides from timeline graphs, and groups reminders by time of day.": (
        "归入补剂列表、隐藏时间轴曲线，并按时段合并提醒。",
        "歸入補充品列表、隱藏時間軸曲線，並按時段合併提醒。",
    ),
    "Measured by volume or weight: enter concentration per unit, then log how much you took.": (
        "按体积或重量计量：先输入每单位浓度，记录时填写实际用量。",
        "依體積或重量計量：先輸入每單位濃度，紀錄時填寫實際用量。",
    ),
    "Muted Warnings": (
        "已静音提示",
        "已靜音提示",
    ),
    "Optional dose tiers, in your chosen unit.": (
        "可选剂量分级，使用你选择的单位。",
        "可選劑量分級，使用你選擇的單位。",
    ),
    "Original name: %@": (
        "原名：%@",
        "原名：%@",
    ),
    "Peaked %@ (%lld%%) about %@ after the first dose": (
        "首次服用后约 %3$@ 达到峰值：%1$@（%2$lld%%）",
        "首次服用後約 %3$@ 達到峰值：%1$@（%2$lld%%）",
    ),
    "Peaked %@ about %@ after the first dose": (
        "首次服用后约 %2$@ 达到峰值：%1$@",
        "首次服用後約 %2$@ 達到峰值：%1$@",
    ),
    "Product name": (
        "产品名称",
        "產品名稱",
    ),
    "Product name (e.g. Oral solution)": (
        "产品名称（如口服液）",
        "產品名稱（如口服液）",
    ),
    "Reminds quietly at %@ only if not yet logged.": (
        "如果届时尚未记录，将于 %@ 合并安静提醒。",
        "如果屆時尚未紀錄，將於 %@ 合併安靜提醒。",
    ),
    "Reminds quietly without an alarm.": (
        "安静提醒，不响铃。",
        "安靜提醒，不響鈴。",
    ),
    "Restock %@": (
        "补货 %@",
        "補貨 %@",
    ),
    "Shares one grouped reminder per time of day with your other quiet meds.": (
        "与其他安静用药按时段共享一条合并提醒。",
        "與其他安靜用藥按時段共享一條合併提醒。",
    ),
    "Strength is per %@, and logging asks for the weight you took.": (
        "浓度以每 %@ 计，记录时会询问服用重量。",
        "濃度以每 %@ 計，紀錄時會詢問服用重量。",
    ),
    "Strength is per mL, and logging asks for the volume you took.": (
        "浓度以每 mL 计，记录时会询问服用体积。",
        "濃度以每 mL 計，紀錄時會詢問服用體積。",
    ),
    "This removes the appointment and its ^[%lld saved question](inflect: true).": (
        "这将删除此次就诊预约及其 %lld 个已保存问题。",
        "這將刪除此次就診預約及其 %lld 個已儲存問題。",
    ),
    "This removes the appointment from your Diary.": (
        "这将从日记中删除此次就诊预约。",
        "這將從日記中刪除此次就診預約。",
    ),
    "Unmutes warnings for %@ and %@": (
        "取消静音 %1$@ 与 %2$@ 的警告",
        "取消靜音 %1$@ 與 %2$@ 的警告",
    ),
    # QA Waves 1-3
    "Your Invite": ("我的邀请", "我的邀請"),
    "They scan your invite.": ("对方扫描你的邀请即可。", "對方掃描你的邀請即可。"),
    "person.name": ("名字", "名字"),
    "%@'s Meds": ("%@ 的用药", "%@ 的用藥"),
    "%@ · Apple Health": ("%@ · Apple 健康", "%@ · Apple 健康"),
    "New devices join another journal": ("新设备会加入另一本日记", "新裝置會加入另一本日記"),
    "Devices on your Apple Account are added automatically to a journal kept on another of your devices. To add one to this journal, use Connect with a Code.": (
        "你 Apple 账户里的设备会自动加入你另一台设备上的日记。要把设备添加到这本日记，请使用“用代码连接”。",
        "你 Apple 帳號裡的裝置會自動加入你另一台裝置上的日記。要把裝置加入這本日記，請使用「用代碼連線」。",
    ),
    "%@ typed the code.": ("已在 %@ 上输入代码。", "已在 %@ 上輸入代碼。"),
    "Waiting for %@ to confirm…": ("正在等待 %@ 确认…", "正在等待 %@ 確認…"),
    "Choose sessions to export": ("选择要导出的场次", "選擇要匯出的場次"),
    "No sessions yet": ("还没有场次", "還沒有場次"),
    "Nothing to rate yet": ("暂时没有可评分的内容", "暫時沒有可評分的內容"),
    "Keep rating %@": ("继续评分：%@", "繼續評分：%@"),
    "Rate 1 more day of %@": ("再评分 1 天：%@", "再評分 1 天：%@"),
    "Rate %lld more days of %@": ("再评分 %lld 天：%@", "再評分 %lld 天：%@"),
    'Medications and stimulants ask "Did it work?" in a session check-in.': (
        "药物和兴奋剂会在场次回访中问“起效了吗？”",
        "藥物和興奮劑會在場次回訪中問「起效了嗎？」",
    ),
    "A comparison needs %lld rated days on each side, by time, amount, weekday or caffeine.": (
        "每组比较需要各有 %lld 个已评分的日子，按时间、剂量、星期几或咖啡因分组。",
        "每組比較需要各有 %lld 個已評分的日子，按時間、劑量、星期幾或咖啡因分組。",
    ),
    'Answer "Did it work?" in a session check-in, once a day.': (
        "每天一次，在场次回访中回答“起效了吗？”。",
        "每天一次，在場次回訪中回答「起效了嗎？」。",
    ),
    "Rate Your Latest Session": ("为最近一个场次评分", "為最近一個場次評分"),
    "Your own days, with no control group. A difference is not a cause.": (
        "只用你自己的日子，没有对照组。差异不代表原因。",
        "只用你自己的日子，沒有對照組。差異不代表原因。",
    ),
    "The Diary is one page a day: a few questions from 1 to 5 and a note. Fill in a few days to compare them here.": (
        "手账每天一页：几个 1 到 5 分的问题和一条备注。填几天后就能在这里比较。",
        "手帳每天一頁：幾個 1 到 5 分的問題和一則備註。填幾天後就能在這裡比較。",
    ),
    "Open Diary": ("打开手账", "打開手帳"),
    "Coffee": ("咖啡", "咖啡"),
    "Tea": ("茶", "茶"),
    "Every substance, by class": ("按类别浏览所有物质", "按類別瀏覽所有物質"),
    "Timeline Settings…": ("时间轴设置…", "時間軸設定…"),
    "Open Piru to see your session here.": (
        "打开 Piru 即可在这里查看场次。",
        "打開 Piru 即可在這裡查看場次。",
    ),
    "Still no answer from the App Store.": ("App Store 仍未响应。", "App Store 仍未回應。"),
    "Sharp": ("清醒", "清醒"),
    "More Options": ("更多选项", "更多選項"),
    "Settings…": ("设置…", "設定…"),
    "Display": ("显示", "顯示"),
    "Hour Axis": ("小时轴", "小時軸"),
    "Places doses along the hours. When off, they stack as a list.": (
        "按小时排列剂量。关闭时，剂量会排成列表。",
        "按小時排列劑量。關閉時，劑量會排成列表。",
    ),
    "One line per dose, without the route.": (
        "每个剂量一行，不显示途径。",
        "每個劑量一行，不顯示途徑。",
    ),
    "Shortens long stretches with no doses.": ("缩短没有剂量的长时段。", "縮短沒有劑量的長時段。"),
    "How much room an hour takes.": ("每小时占用的空间。", "每小時佔用的空間。"),
    "Small": ("小", "小"),
    "Larger": ("更大", "更大"),
    "Largest": ("最大", "最大"),
    "Curves Show": ("曲线显示", "曲線顯示"),
    "The shape beside each dose: how strongly it is felt, or how much is still in your body.": (
        "每个剂量旁边的形状：感受有多强，或体内还剩多少。",
        "每個劑量旁邊的形狀：感受有多強，或體內還剩多少。",
    ),
    "Effect": ("效应", "效應"),
    "Amount in Body": ("体内含量", "體內含量"),
    "Full Width Means": ("满宽代表", "滿寬代表"),
    "A heavy dose of that substance, or the largest dose of it you logged in a period.": (
        "该物质的大剂量，或你在一段时间内记录的最大剂量。",
        "該物質的大劑量，或你在一段時間內記錄的最大劑量。",
    ),
    "Heavy Dose": ("大剂量", "大劑量"),
    "Zoom, curves, hour axis, compact entries, and hidden substances": (
        "缩放、曲线、小时轴、紧凑记录和隐藏的物质",
        "縮放、曲線、小時軸、精簡記錄和隱藏的物質",
    ),
    "Day start hour, entry times, hidden classes, and adherence": (
        "一天开始的时间、记录时间、隐藏的类别和依从性",
        "一天開始的時間、記錄時間、隱藏的類別和依從性",
    ),
    "Logged entries": ("已记录的条目", "已記錄的條目"),
    "Modeling effects…": ("正在建模效应…", "正在建模效應…"),
    "Estimated sleep onset vs. usual bedtime (hours)": (
        "预计入睡时间与平时就寝时间之差（小时）",
        "預計入睡時間與平時就寢時間之差（小時）",
    ),
    "≥%@ h": ("≥%@ 小时", "≥%@ 小時"),
    # ws2: public web links, AI & Agents, Shortcuts read actions, menu bar, Live Timeline
    "Show Piru in Menu Bar": ("在菜单栏中显示 Piru", "在選單列中顯示 Piru"),
    "Open at Login": ("登录时打开", "登入時開啟"),
    "Piru stays in the menu bar after its window closes.": (
        "关闭窗口后，Piru 仍会留在菜单栏中。",
        "關閉視窗後，Piru 仍會留在選單列中。",
    ),
    "Quit Piru": ("退出 Piru", "結束 Piru"),
    "next phase in %@": ("%@ 后进入下一阶段", "%@ 後進入下一階段"),
    "The session's phase in the menu bar, and opening at login": (
        "在菜单栏中显示场次阶段，以及登录时打开",
        "在選單列中顯示場次階段，以及登入時開啟",
    ),
    "Public Web Link": ("公开网页链接", "公開網頁連結"),
    "A page anyone with the link can open. Encrypted on your device.": (
        "任何拥有链接的人都能打开的网页。在你的设备上加密。",
        "任何擁有連結的人都能開啟的網頁。在你的裝置上加密。",
    ),
    "Create Link…": ("创建链接…", "建立連結…"),
    "Live · auto-updating": ("实时 · 自动更新", "即時 · 自動更新"),
    "Snapshot": ("快照", "快照"),
    "Expires in ^[%lld day](inflect: true)": ("%lld 天后过期", "%lld 天後過期"),
    "Expires in ^[%lld hour](inflect: true)": ("%lld 小时后过期", "%lld 小時後過期"),
    "Expires within the hour": ("一小时内过期", "一小時內過期"),
    "Expired": ("已过期", "已過期"),
    "Copy Link": ("复制链接", "複製連結"),
    "Update Link": ("更新链接", "更新連結"),
    "Updating…": ("正在更新…", "正在更新…"),
    "Delete Link": ("删除链接", "刪除連結"),
    "Deleting…": ("正在删除…", "正在刪除…"),
    "Delete this link?": ("要删除此链接吗？", "要刪除此連結嗎？"),
    "Anyone who opens it sees that it's gone. A deleted link can't be brought back.": (
        "打开它的人会看到它已不存在。删除的链接无法恢复。",
        "開啟它的人會看到它已不存在。刪除的連結無法復原。",
    ),
    "The link is off this device. Piru asks the server to delete it again the next time it opens.": (
        "链接已从此设备移除。Piru 下次打开时会再次请求服务器删除它。",
        "連結已從此裝置移除。Piru 下次開啟時會再次請求伺服器刪除它。",
    ),
    "Names on the Link": ("链接上的名称", "連結上的名稱"),
    "^[%lld dose](inflect: true) · ^[%lld note](inflect: true)": (
        "%lld 份剂量 · %lld 条备注",
        "%lld 份劑量 · %lld 則備註",
    ),
    "With these choices, the link would show no doses.": (
        "按这些选项，链接上不会显示任何剂量。",
        "按這些選項，連結上不會顯示任何劑量。",
    ),
    "On the Link": ("链接上显示", "連結上顯示"),
    "Times": ("时间", "時間"),
    "Since First Dose": ("自首剂起", "自首劑起"),
    "Clock Times": ("时钟时间", "時鐘時間"),
    "Session Title": ("场次标题", "場次標題"),
    "Heart Rate in Notes": ("备注中的心率", "備註中的心率"),
    "Background Meds": ("日常用药", "日常用藥"),
    "Auto-Update While Active": ("进行中时自动更新", "進行中時自動更新"),
    "While the session is active, the link follows your edits. It stops once the session ends.": (
        "场次进行中时，链接会随你的编辑更新。场次结束后即停止。",
        "場次進行中時，連結會隨你的編輯更新。場次結束後即停止。",
    ),
    "Link Lasts": ("链接有效期", "連結有效期"),
    "While Viewed": ("有人查看时", "有人檢視時"),
    "7 Days": ("7 天", "7 天"),
    "30 Days": ("30 天", "30 天"),
    "Removed ^[%lld day](inflect: true) after the last time someone opens it.": (
        "最后一次有人打开后 %lld 天移除。",
        "最後一次有人開啟後 %lld 天移除。",
    ),
    "A link opened more often stays up until you delete it. Deleting Piru doesn't delete it.": (
        "打开得比这更频繁的链接会一直保留，直到你删除它。删除 Piru 不会删除链接。",
        "開啟得比這更頻繁的連結會一直保留，直到你刪除它。刪除 Piru 不會刪除連結。",
    ),
    "Create Link": ("创建链接", "建立連結"),
    "Creating…": ("正在创建…", "正在建立…"),
    "Encrypted on your device · hosted at %@": (
        "在你的设备上加密 · 托管于 %@",
        "在你的裝置上加密 · 託管於 %@",
    ),
    "Offline Link": ("离线链接", "離線連結"),
    "Copy Offline Link": ("复制离线链接", "複製離線連結"),
    "Share Offline Link": ("分享离线链接", "分享離線連結"),
    "The whole session is in the link itself. Nothing is uploaded, and it can't be updated or deleted.": (
        "整个场次都在链接本身之中。不会上传任何内容，链接也无法更新或删除。",
        "整個場次都在連結本身之中。不會上傳任何內容，連結也無法更新或刪除。",
    ),
    "Server Settings": ("服务器设置", "伺服器設定"),
    "Name a share server for your relay to make links that can be updated and deleted.": (
        "为你的中继服务器指定一台分享服务器，即可创建可更新、可删除的链接。",
        "為你的中繼伺服器指定一台分享伺服器，即可建立可更新、可刪除的連結。",
    ),
    "Public links are made from your own journal.": (
        "公开链接只能从你自己的日记创建。",
        "公開連結只能從你自己的日記建立。",
    ),
    "Your own relay has no share server set.": (
        "你自己的中继服务器尚未设置分享服务器。",
        "你自己的中繼伺服器尚未設定分享伺服器。",
    ),
    "This device has lost its server address. Set it in Settings to make links.": (
        "此设备的服务器地址已丢失。请在设置中重新设置后再创建链接。",
        "此裝置的伺服器位址已遺失。請在設定中重新設定後再建立連結。",
    ),
    "This session is too long for a link. It fits without notes.": (
        "此场次太长，链接放不下。去掉备注后可以放下。",
        "此場次太長，連結放不下。去掉備註後可以放下。",
    ),
    "This session is too long for a link. It fits without background meds.": (
        "此场次太长，链接放不下。去掉日常用药后可以放下。",
        "此場次太長，連結放不下。去掉日常用藥後可以放下。",
    ),
    "This session is too long for a link. It fits without heart rate.": (
        "此场次太长，链接放不下。去掉心率后可以放下。",
        "此場次太長，連結放不下。去掉心率後可以放下。",
    ),
    "This session is too long for a link.": (
        "此场次太长，链接放不下。",
        "此場次太長，連結放不下。",
    ),
    "This link is already being updated.": ("此链接正在更新中。", "此連結正在更新中。"),
    "The link is gone from the server. It expired or was deleted on another device.": (
        "服务器上已没有此链接。它已过期，或已在另一台设备上删除。",
        "伺服器上已沒有此連結。它已過期，或已在另一部裝置上刪除。",
    ),
    "The server didn't accept this device's key for the link.": (
        "服务器不接受此设备用于该链接的密钥。",
        "伺服器不接受此裝置用於該連結的金鑰。",
    ),
    "Too many links from this network. Try again in ^[%lld minute](inflect: true).": (
        "来自此网络的链接过多。请在 %lld 分钟后重试。",
        "來自此網路的連結過多。請在 %lld 分鐘後再試一次。",
    ),
    "Too many links from this network. Try again later.": (
        "来自此网络的链接过多。请稍后重试。",
        "來自此網路的連結過多。請稍後再試一次。",
    ),
    "The server is busy. Try again in ^[%lld minute](inflect: true).": (
        "服务器繁忙。请在 %lld 分钟后重试。",
        "伺服器忙碌中。請在 %lld 分鐘後再試一次。",
    ),
    "The server is busy. Try again later.": (
        "服务器繁忙。请稍后重试。",
        "伺服器忙碌中。請稍後再試一次。",
    ),
    "The server couldn't make a new link. Try again.": (
        "服务器无法创建新链接。请重试。",
        "伺服器無法建立新連結。請再試一次。",
    ),
    "This server needs a newer version of Piru.": (
        "此服务器需要更新版本的 Piru。",
        "此伺服器需要更新版本的 Piru。",
    ),
    "That address doesn't answer as a Piru share server.": (
        "该地址没有以 Piru 分享服务器的身份响应。",
        "該位址沒有以 Piru 分享伺服器的身分回應。",
    ),
    "The server has a certificate this device doesn't trust.": (
        "服务器的证书不受此设备信任。",
        "伺服器的憑證不受此裝置信任。",
    ),
    "The server didn't answer. Check your connection and try again.": (
        "服务器没有响应。请检查网络连接后重试。",
        "伺服器沒有回應。請檢查網路連線後再試一次。",
    ),
    "The server refused the request (error %lld).": (
        "服务器拒绝了请求（错误 %lld）。",
        "伺服器拒絕了請求（錯誤 %lld）。",
    ),
    "Piru couldn't save the link. Try again.": (
        "Piru 无法保存链接。请重试。",
        "Piru 無法儲存連結。請再試一次。",
    ),
    "Something went wrong. Try again.": ("出了点问题。请重试。", "發生錯誤。請再試一次。"),
    "Live link": ("实时链接", "即時連結"),
    "Link shared": ("已分享链接", "已分享連結"),
    "Shows the session's public web link": ("显示此场次的公开网页链接", "顯示此場次的公開網頁連結"),
    "Public Links": ("公开链接", "公開連結"),
    "Public web links to your sessions are hosted here. Each is encrypted on your device, and the key stays in the link.": (
        "你场次的公开网页链接托管在这里。每个链接都在你的设备上加密，密钥只保存在链接中。",
        "你場次的公開網頁連結託管在這裡。每個連結都在你的裝置上加密，金鑰只保存在連結中。",
    ),
    "Share Server": ("分享服务器", "分享伺服器"),
    "Share server address": ("分享服务器地址", "分享伺服器位址"),
    "Use This Server": ("使用此服务器", "使用此伺服器"),
    "Stop Using a Share Server": ("停用分享服务器", "停用分享伺服器"),
    "New public links are hosted at %@. Links made before stay on their own server.": (
        "新的公开链接托管在 %@。之前创建的链接仍保留在原来的服务器上。",
        "新的公開連結託管在 %@。之前建立的連結仍保留在原來的伺服器上。",
    ),
    "The server that hosts public web links, running piru-shares. Without one, a session goes out as an offline link that carries it whole.": (
        "托管公开网页链接的服务器，运行 piru-shares。没有它时，场次会以离线链接分享，链接中包含整个场次。",
        "託管公開網頁連結的伺服器，執行 piru-shares。沒有它時，場次會以離線連結分享，連結中包含整個場次。",
    ),
    "Enter the server's name, like shares.example.org.": (
        "请输入服务器的名称，例如 shares.example.org。",
        "請輸入伺服器的名稱，例如 shares.example.org。",
    ),
    "Your ^[%lld public web link](inflect: true)": (
        "你的 %lld 个公开网页链接",
        "你的 %lld 個公開網頁連結",
    ),
    "Deleted from the server too, so they stop opening. A server that can't be reached now is asked again later.": (
        "也会从服务器上删除，之后将无法打开。目前连接不上的服务器，稍后会再次请求删除。",
        "也會從伺服器上刪除，之後將無法開啟。目前連線不上的伺服器，稍後會再次請求刪除。",
    ),
    "Public Links Still Up": ("公开链接仍可访问", "公開連結仍可存取"),
    "^[%lld public web link](inflect: true) couldn't be deleted from the server yet. Piru keeps asking while it stays open.": (
        "有 %lld 个公开网页链接尚未从服务器删除。Piru 保持打开期间会继续请求。",
        "有 %lld 個公開網頁連結尚未從伺服器刪除。Piru 保持開啟期間會繼續請求。",
    ),
    "^[%lld public web link](inflect: true) couldn't be deleted from the server yet. Piru asks again the next time it opens with a connection.": (
        "有 %lld 个公开网页链接尚未从服务器删除。Piru 下次在联网状态下打开时会再次请求。",
        "有 %lld 個公開網頁連結尚未從伺服器刪除。Piru 下次在連網狀態下開啟時會再次請求。",
    ),
    "AI & Agents": ("AI 与智能体", "AI 與代理程式"),
    "What agents and Shortcuts may read, changes waiting for you, and activity": (
        "智能体和快捷指令可读取的内容、待你确认的更改及活动",
        "代理程式和捷徑可讀取的內容、待你確認的變更及活動",
    ),
    "Piru couldn't read this device's agents file, so every agent is paused and Shortcuts can't read your journal.": (
        "Piru 无法读取此设备的智能体文件，因此所有智能体都已暂停，快捷指令也无法读取你的日记。",
        "Piru 無法讀取此裝置的代理程式檔案，因此所有代理程式都已暫停，捷徑也無法讀取你的日記。",
    ),
    "Reset Agents": ("重置智能体", "重設代理程式"),
    "Reset Agents?": ("要重置智能体吗？", "要重設代理程式嗎？"),
    "Every agent is removed and its token stops working. Shortcuts go back to their defaults. Your journal is untouched.": (
        "所有智能体都会被移除，其令牌随即失效。快捷指令的设置恢复默认。你的日记不受影响。",
        "所有代理程式都會被移除，其權杖隨即失效。捷徑的設定恢復預設。你的日記不受影響。",
    ),
    "Pause All Agents": ("暂停所有智能体", "暫停所有代理程式"),
    "While paused, every agent's call is refused. Shortcuts follow their own switch.": (
        "暂停期间，所有智能体的调用都会被拒绝。快捷指令由它自己的开关控制。",
        "暫停期間，所有代理程式的呼叫都會被拒絕。捷徑由它自己的開關控制。",
    ),
    "Agents such as Claude connect to Piru for Mac, which lists them and asks you before they change anything. Here, Shortcuts can read your journal.": (
        "Claude 等智能体可连接 Mac 版 Piru；Piru 会列出它们，并在它们更改任何内容前先询问你。在这台设备上，快捷指令可以读取你的日记。",
        "Claude 等代理程式可連接 Mac 版 Piru；Piru 會列出它們，並在它們變更任何內容前先詢問你。在這部裝置上，捷徑可以讀取你的日記。",
    ),
    "Agents": ("智能体", "代理程式"),
    "Add Agent": ("添加智能体", "新增代理程式"),
    "An agent reads only what you allow it, and its token works on this Mac alone.": (
        "智能体只能读取你允许的内容，其令牌仅在这台 Mac 上有效。",
        "代理程式只能讀取你允許的內容，其權杖僅在這台 Mac 上有效。",
    ),
    "Revoked": ("已撤销", "已撤銷"),
    "Last used %@": ("上次使用：%@", "上次使用：%@"),
    "Never used": ("从未使用", "從未使用"),
    "Shortcuts Can Read Your Journal": ("快捷指令可读取你的日记", "捷徑可讀取你的日記"),
    "What Shortcuts Can Read": ("快捷指令可读取的内容", "捷徑可讀取的內容"),
    "Piru's Shortcuts actions, such as Get Piru Brief, read only what you allow here. Logging a dose from a shortcut is not affected.": (
        "Piru 的快捷指令操作（如“获取 Piru 简报”）只能读取你在此允许的内容。通过快捷指令记录剂量不受影响。",
        "Piru 的捷徑動作（如「取得 Piru 簡報」）只能讀取你在此允許的內容。透過捷徑記錄劑量不受影響。",
    ),
    "Every call an agent or a shortcut made, and what Piru answered. The log keeps no values: no substance, amount or note.": (
        "智能体或快捷指令的每次调用，以及 Piru 的应答。日志不保存任何值：没有物质、剂量或备注。",
        "代理程式或捷徑的每次呼叫，以及 Piru 的回應。日誌不保存任何值：沒有物質、劑量或備註。",
    ),
    "A shortcut can pass what it reads to any app or service it uses.": (
        "快捷指令可以把读取到的内容传给它使用的任何 App 或服务。",
        "捷徑可以把讀取到的內容傳給它使用的任何 App 或服務。",
    ),
    "The substance catalog and its interaction rules. Nothing from your journal.": (
        "物质目录及其相互作用规则。不含你日记中的任何内容。",
        "物質目錄及其交互作用規則。不含你日記中的任何內容。",
    ),
    "What's Active Now": ("当前活跃的剂量", "目前活躍的劑量"),
    "Doses still acting, their phases, and how they interact.": (
        "仍在起效的剂量、所处阶段及其相互作用。",
        "仍在起效的劑量、所處階段及其交互作用。",
    ),
    "Past sessions and doses.": ("过去的场次和剂量。", "過去的場次和劑量。"),
    "Your whole history.": ("你的全部历史记录。", "你的全部歷史記錄。"),
    "Your tolerance estimate for each kind of substance.": (
        "你对每类物质的耐受性估算。",
        "你對每類物質的耐受性估算。",
    ),
    "Usage summaries and how your routine was kept.": (
        "使用情况摘要，以及用药安排的执行情况。",
        "使用情況摘要，以及用藥安排的執行情況。",
    ),
    "Everything you typed: notes, summaries, effects and tags.": (
        "你输入的所有内容：备注、总结、效应和标签。",
        "你輸入的所有內容：備註、總結、效應和標籤。",
    ),
    "Stock & Routine": ("库存与用药安排", "庫存與用藥安排"),
    "What you have on hand and your meds schedule.": (
        "你的现有存量和用药计划。",
        "你的現有存量和用藥計畫。",
    ),
    "Vitals": ("生命体征", "生命徵象"),
    "Heart rate and body weight.": ("心率和体重。", "心率和體重。"),
    "Where each dose was logged.": ("每份剂量的记录地点。", "每份劑量的記錄地點。"),
    "substance info": ("物质信息", "物質資訊"),
    "active now": ("当前活跃", "目前活躍"),
    "history": ("历史记录", "歷史記錄"),
    "insights": ("洞察", "洞察"),
    "notes": ("备注", "備註"),
    "stock": ("库存", "庫存"),
    "vitals": ("生命体征", "生命徵象"),
    "places": ("地点", "地點"),
    "Reads nothing": ("不读取任何内容", "不讀取任何內容"),
    "How Far Back": ("回溯范围", "回溯範圍"),
    "1 Year": ("1 年", "1 年"),
    "Token": ("令牌", "權杖"),
    "Copy Token": ("复制令牌", "複製權杖"),
    "Piru keeps only a fingerprint of this token, so it won't be shown again. Give it to the agent now.": (
        "Piru 只保存此令牌的指纹，因此它不会再次显示。请现在就把它交给智能体。",
        "Piru 只儲存此權杖的指紋，因此它不會再次顯示。請現在就把它交給代理程式。",
    ),
    "What It Reads": ("可读取的内容", "可讀取的內容"),
    "Stock & Routine is on because this agent may restock: it can't add to stock it can't read.": (
        "此智能体可以补充库存，因此“库存与用药安排”已打开：它无法补充自己读取不到的库存。",
        "此代理程式可以補充庫存，因此「庫存與用藥安排」已開啟：它無法補充自己讀取不到的庫存。",
    ),
    "Private Details": ("私密信息", "私密資訊"),
    "Answer While Piru Is Locked": ("Piru 锁定时仍可应答", "Piru 鎖定時仍可回應"),
    "While Piru is locked, an agent allowed to answer can read but never change anything.": (
        "Piru 锁定时，获准应答的智能体只能读取，不能更改任何内容。",
        "Piru 鎖定時，獲准回應的代理程式只能讀取，不能變更任何內容。",
    ),
    "What It Changes": ("可更改的内容", "可變更的內容"),
    "Changes": ("更改方式", "變更方式"),
    "Can't Write": ("不可写入", "不可寫入"),
    "Asks Each Time": ("每次询问", "每次詢問"),
    "Writes Within Limits": ("在限额内写入", "在限額內寫入"),
    "This agent only reads.": ("此智能体只能读取。", "此代理程式只能讀取。"),
    "Each change waits in Piru until you approve it. Nothing is written before that.": (
        "每项更改都会在 Piru 中等待你批准，在此之前不会写入任何内容。",
        "每項變更都會在 Piru 中等待你核准，在此之前不會寫入任何內容。",
    ),
    "Changes are written at once, within the limits below.": (
        "更改会立即写入，但不超出以下限额。",
        "變更會立即寫入，但不超出以下限額。",
    ),
    "Log Doses": ("记录剂量", "記錄劑量"),
    "Add Session Notes": ("添加场次备注", "新增場次備註"),
    "An agent only adds to your journal. It can't edit or delete anything in it.": (
        "智能体只能向你的日记添加内容，无法编辑或删除其中的任何内容。",
        "代理程式只能在你的日記中新增內容，無法編輯或刪除其中的任何內容。",
    ),
    "Limits": ("限额", "限額"),
    "Changes a Day": ("每日更改次数", "每日變更次數"),
    "How Far Back It Can Log": ("可往前记录多久", "可往前記錄多久"),
    "Refuse Dangerous Combinations": ("拒绝危险组合", "拒絕危險組合"),
    "A dose the interaction rules rank dangerous with what's active isn't written. When the agent can't see everything that may still be active, its doses wait for you instead.": (
        "相互作用规则判定与当前活跃剂量组合危险的剂量不会写入。当智能体看不到所有可能仍在起效的剂量时，它的剂量会改为等你确认。",
        "交互作用規則判定與目前活躍劑量組合危險的劑量不會寫入。當代理程式看不到所有可能仍在起效的劑量時，它的劑量會改為等你確認。",
    ),
    "Changes waiting for your approval count toward the daily limit.": (
        "等待你批准的更改也计入每日限额。",
        "等待你核准的變更也計入每日限額。",
    ),
    "Replace Token": ("更换令牌", "更換權杖"),
    "Replace the Token?": ("要更换令牌吗？", "要更換權杖嗎？"),
    "The current token stops working at once. You'll give the agent the new one.": (
        "当前令牌会立即失效。你需要把新令牌交给智能体。",
        "目前的權杖會立即失效。你需要把新權杖交給代理程式。",
    ),
    "Remove Agent": ("移除智能体", "移除代理程式"),
    "Its token stops working at once, and the changes it has waiting are dropped. Its past calls stay in the activity log.": (
        "其令牌会立即失效，待确认的更改也会被丢弃。它过去的调用仍保留在活动日志中。",
        "其權杖會立即失效，待確認的變更也會被捨棄。它過去的呼叫仍保留在活動日誌中。",
    ),
    "Nothing Waiting": ("没有待确认的更改", "沒有待確認的變更"),
    "When an agent that asks each time wants to change your journal, the change waits here.": (
        "当设为“每次询问”的智能体想更改你的日记时，更改会在这里等待。",
        "當設為「每次詢問」的代理程式想變更你的日記時，變更會在這裡等待。",
    ),
    "Log a Dose": ("记录一份剂量", "記錄一份劑量"),
    "Add a Note": ("添加备注", "新增備註"),
    "The interaction rules rank this dose dangerous with what you've logged.": (
        "相互作用规则判定此剂量与你已记录的剂量组合危险。",
        "交互作用規則判定此劑量與你已記錄的劑量組合危險。",
    ),
    "Approve": ("批准", "核准"),
    "Reject": ("拒绝", "拒絕"),
    "Not Approved": ("未批准", "未核准"),
    "This change is gone: it expired, or the journal on screen changed since it was asked for.": (
        "此更改已失效：它已过期，或屏幕上的日记在提出请求后已更换。",
        "此變更已失效：它已過期，或螢幕上的日記在提出請求後已更換。",
    ),
    "Unlock Piru to approve changes.": ("解锁 Piru 后才能批准更改。", "解鎖 Piru 後才能核准變更。"),
    "This agent may no longer make this change.": (
        "此智能体已无权进行此更改。",
        "此代理程式已無權進行此變更。",
    ),
    "This agent has used all its changes for the last 24 hours.": (
        "此智能体已用完过去 24 小时内的全部更改次数。",
        "此代理程式已用完過去 24 小時內的全部變更次數。",
    ),
    "The time of this change is outside what this agent may write.": (
        "此更改的时间超出了此智能体可写入的范围。",
        "此變更的時間超出了此代理程式可寫入的範圍。",
    ),
    "The interaction rules rank this dose dangerous with what's active now, and this agent's settings refuse such a dose. You can log it yourself.": (
        "相互作用规则判定此剂量与当前活跃的剂量组合危险，而此智能体的设置会拒绝这类剂量。你可以自己记录它。",
        "交互作用規則判定此劑量與目前活躍的劑量組合危險，而此代理程式的設定會拒絕這類劑量。你可以自己記錄它。",
    ),
    "Piru doesn't know this substance.": ("Piru 不认识这种物质。", "Piru 不認得這種物質。"),
    "The amount's unit doesn't fit this substance.": (
        "该剂量的单位不适用于这种物质。",
        "該劑量的單位不適用於這種物質。",
    ),
    "Piru couldn't make this change.": ("Piru 无法进行此更改。", "Piru 無法進行此變更。"),
    "This change would now save something different from what was shown. Ask the agent to propose it again.": (
        "此更改现在保存的内容会与显示的不同。请让智能体重新提出。",
        "此變更現在儲存的內容會與顯示的不同。請讓代理程式重新提出。",
    ),
    "No Activity": ("暂无活动", "尚無活動"),
    "Calls from agents and shortcuts appear here.": (
        "智能体和快捷指令的调用会显示在这里。",
        "代理程式和捷徑的呼叫會顯示在這裡。",
    ),
    "Show More": ("显示更多", "顯示更多"),
    "Unknown token": ("未知令牌", "未知權杖"),
    "Answered": ("已应答", "已回應"),
    "Refused: token not accepted": ("已拒绝：令牌未被接受", "已拒絕：權杖未被接受"),
    "Refused: Shortcuts can't read your journal": (
        "已拒绝：快捷指令无权读取你的日记",
        "已拒絕：捷徑無權讀取你的日記",
    ),
    "Refused: not allowed for this agent": (
        "已拒绝：此智能体无此权限",
        "已拒絕：此代理程式無此權限",
    ),
    "Refused: Piru was locked": ("已拒绝：Piru 已锁定", "已拒絕：Piru 已鎖定"),
    "Refused: agents paused": ("已拒绝：智能体已暂停", "已拒絕：代理程式已暫停"),
    "Refused: too many calls": ("已拒绝：调用过多", "已拒絕：呼叫過多"),
    "Refused: out of changes for today": (
        "已拒绝：今日更改次数已用完",
        "已拒絕：今日變更次數已用完",
    ),
    "Refused: outside this agent's limits": (
        "已拒绝：超出此智能体的限额",
        "已拒絕：超出此代理程式的限額",
    ),
    "Refused: dangerous combination": ("已拒绝：危险组合", "已拒絕：危險組合"),
    "Refused: changed since it was shown": ("已拒绝：显示后内容已变化", "已拒絕：顯示後內容已變動"),
    "Failed: %@": ("失败：%@", "失敗：%@"),
    "Substance: %@": ("物质：%@", "物質：%@"),
    "(asked as “%@”)": ("（原请求为“%@”）", "（原請求為「%@」）"),
    "Salt form: %@": ("盐形式：%@", "鹽形式：%@"),
    "Amount: %@": ("剂量：%@", "劑量：%@"),
    "unknown": ("未知", "未知"),
    "(asked as %@)": ("（原请求为 %@）", "（原請求為 %@）"),
    "unit is Piru's default": ("单位为 Piru 默认", "單位為 Piru 預設"),
    "Piru's default": ("Piru 默认", "Piru 預設"),
    "Time: %@": ("时间：%@", "時間：%@"),
    "Stomach: %@, not kept: only an oral dose records it": (
        "进食状态：%@，不保留：只有口服剂量会记录它",
        "進食狀態：%@，不保留：只有口服劑量會記錄它",
    ),
    "Note: %@": ("备注：%@", "備註：%@"),
    "Goes to the session running when you approve, or the latest one.": (
        "将加入你批准时正在进行的场次，或最近的场次。",
        "將加入你核准時正在進行的場次，或最近的場次。",
    ),
    "Kind: %@": ("类型：%@", "類型：%@"),
    "Observation": ("观察", "觀察"),
    "Shulgin rating: %@": ("舒尔金评级：%@", "舒爾金評級：%@"),
    "Mood: %@": ("心情：%@", "心情：%@"),
    "Energy: %@": ("精力：%@", "精力：%@"),
    "Social: %@": ("社交：%@", "社交：%@"),
    "Worked: %@": ("起效：%@", "起效：%@"),
    "Effects: %@": ("效应：%@", "效應：%@"),
    "Item: %@": ("项目：%@", "項目：%@"),
    "Add: %@": ("增加：%@", "增加：%@"),
    "in the item's own unit": ("以该项目自己的单位计", "以該項目自己的單位計"),
    "Get Active State": ("获取当前活跃状态", "取得目前活躍狀態"),
    "Reads what is active now: each dose's phase, modeled elimination and interactions, without opening Piru.": (
        "不打开 Piru 即读取当前活跃的剂量：每份剂量的阶段、模型估算的消除情况和相互作用。",
        "不開啟 Piru 即讀取目前活躍的劑量：每份劑量的階段、模型估算的消除情況和交互作用。",
    ),
    "Get what is active now as ${format}": (
        "以 ${format} 格式获取当前活跃的剂量",
        "以 ${format} 格式取得目前活躍的劑量",
    ),
    "Get Recent Sessions": ("获取最近的场次", "取得最近的場次"),
    "Reads your recent sessions and their doses, without opening Piru.": (
        "不打开 Piru 即读取你最近的场次及其剂量。",
        "不開啟 Piru 即讀取你最近的場次及其劑量。",
    ),
    "Get sessions from the last ${days} days": (
        "获取过去 ${days} 天的场次",
        "取得過去 ${days} 天的場次",
    ),
    "Get Tolerance": ("获取耐受性", "取得耐受性"),
    "Reads the tolerance model's estimate for each receptor class your logged doses reach, without opening Piru.": (
        "不打开 Piru 即读取耐受模型对你所记录剂量涉及的每个受体类别的估算。",
        "不開啟 Piru 即讀取耐受模型對你所記錄劑量涉及的每個受體類別的估算。",
    ),
    "Get tolerance for ${substance}": ("获取 ${substance} 的耐受性", "取得 ${substance} 的耐受性"),
    "Check Interactions": ("检查相互作用", "檢查交互作用"),
    "Checks a substance against another, against what is active now, or both, by the interaction rules and measured findings. Saves nothing.": (
        "依据相互作用规则和实测结果，检查一种物质与另一种物质、与当前活跃的剂量或同时与两者的相互作用。不保存任何内容。",
        "依據交互作用規則和實測結果，檢查一種物質與另一種物質、與目前活躍的劑量或同時與兩者的交互作用。不儲存任何內容。",
    ),
    "Check interactions of ${substance} with ${secondSubstance}": (
        "检查 ${substance} 与 ${secondSubstance} 的相互作用",
        "檢查 ${substance} 與 ${secondSubstance} 的交互作用",
    ),
    "Look Up Substance": ("查询物质", "查詢物質"),
    "Reads Piru's catalog entry for a substance: names, the dose ranges and durations its sources state, half-life and pharmacology.": (
        "读取 Piru 目录中某种物质的条目：名称、来源所述的剂量范围和持续时间、半衰期和药理学。",
        "讀取 Piru 目錄中某種物質的條目：名稱、來源所述的劑量範圍和持續時間、半衰期和藥理學。",
    ),
    "Look up ${substance}": ("查询 ${substance}", "查詢 ${substance}"),
    "Get Insights Summary": ("获取洞察摘要", "取得洞察摘要"),
    "Reads counts over the last days: doses, sessions, the substances logged most and scheduled medications, without opening Piru.": (
        "不打开 Piru 即读取最近几天的统计：剂量、场次、记录最多的物质和定时用药。",
        "不開啟 Piru 即讀取最近幾天的統計：劑量、場次、記錄最多的物質和定時用藥。",
    ),
    "Get insights for ${range}": ("获取 ${range} 的洞察", "取得 ${range} 的洞察"),
    "Get Piru Brief": ("获取 Piru 简报", "取得 Piru 簡報"),
    "Makes a short brief of your journal for a language model in the next step of a shortcut, without opening Piru.": (
        "不打开 Piru 即为你的日记生成一份简短的简报，供快捷指令下一步中的语言模型使用。",
        "不開啟 Piru 即為你的日記產生一份簡短的簡報，供捷徑下一步中的語言模型使用。",
    ),
    "Save Session Note": ("保存场次备注", "儲存場次備註"),
    "Saves a note to your current session without opening Piru.": (
        "不打开 Piru 即将备注保存到你当前的场次。",
        "不開啟 Piru 即將備註儲存到你目前的場次。",
    ),
    "Save ${text} to the current session": (
        "将 ${text} 保存到当前场次",
        "將 ${text} 儲存到目前場次",
    ),
    "Format": ("格式", "格式"),
    "JSON": ("JSON", "JSON"),
    "Only sessions with a dose of this substance.": (
        "仅限含有此物质剂量的场次。",
        "僅限含有此物質劑量的場次。",
    ),
    "Include Notes": ("包含备注", "包含備註"),
    "Adds session titles, summaries and notes when Settings ▸ AI & Agents lets Shortcuts read notes.": (
        "当“设置 ▸ AI 与智能体”允许快捷指令读取备注时，加入场次标题、总结和备注。",
        "當「設定 ▸ AI 與代理程式」允許捷徑讀取備註時，加入場次標題、總結和備註。",
    ),
    "Adds session notes and summaries when Settings ▸ AI & Agents lets Shortcuts read notes.": (
        "当“设置 ▸ AI 与智能体”允许快捷指令读取备注时，加入场次备注和总结。",
        "當「設定 ▸ AI 與代理程式」允許捷徑讀取備註時，加入場次備註和總結。",
    ),
    "Only the classes this substance contributes to.": (
        "仅限此物质所涉及的受体类别。",
        "僅限此物質所涉及的受體類別。",
    ),
    "Leave empty to check without an amount.": ("留空则不按剂量检查。", "留空則不按劑量檢查。"),
    "Second Substance": ("第二种物质", "第二種物質"),
    "Checked as if taken at the same time.": ("按同时服用检查。", "按同時服用檢查。"),
    "Include What Is Active": ("包含当前活跃的剂量", "包含目前活躍的劑量"),
    "Also checks against the doses active now.": (
        "同时检查与当前活跃剂量的相互作用。",
        "同時檢查與目前活躍劑量的交互作用。",
    ),
    "Only this route's dose ranges and durations.": (
        "仅限此给药途径的剂量范围和持续时间。",
        "僅限此給藥途徑的劑量範圍和持續時間。",
    ),
    "Last 30 Days": ("过去 30 天", "過去 30 天"),
    "Last 90 Days": ("过去 90 天", "過去 90 天"),
    "Covers": ("范围", "範圍"),
    "Brief": ("简报", "簡報"),
    "What Is Active Now": ("当前活跃的剂量", "目前活躍的劑量"),
    "The Last 7 Days": ("过去 7 天", "過去 7 天"),
    "The Last 30 Days": ("过去 30 天", "過去 30 天"),
    "Dry Run": ("试运行", "試執行"),
    "Checks the dose against what is active and returns what the models say about it, saving nothing.": (
        "检查该剂量与当前活跃剂量的关系，并返回模型对它的估算，不保存任何内容。",
        "檢查該劑量與目前活躍劑量的關係，並傳回模型對它的估算，不儲存任何內容。",
    ),
    "Shulgin Rating": ("舒尔金评级", "舒爾金評級"),
    "0 (±) to 4 (++++).": ("0（±）到 4（++++）。", "0（±）到 4（++++）。"),
    "-3 low to +3 high.": ("-3 低落到 +3 高涨。", "-3 低落到 +3 高漲。"),
    "-3 sedated to +3 stimulated.": ("-3 镇静到 +3 兴奋。", "-3 鎮靜到 +3 興奮。"),
    "-3 alone to +3 social.": ("-3 想独处到 +3 想社交。", "-3 想獨處到 +3 想社交。"),
    "-1 less than usual, 0 about right, +1 more.": (
        "-1 比平常弱，0 正好，+1 比平常强。",
        "-1 比平常弱，0 剛好，+1 比平常強。",
    ),
    "Effects by name, as the note sheet lists them: euphoria, nausea, time dilation.": (
        "按名称填写效应，与备注页列出的一致：欣快感、恶心、时间拉长。",
        "按名稱填寫效應，與備註頁列出的一致：欣快感、噁心、時間拉長。",
    ),
    "Nothing logged is active right now.": (
        "目前没有记录的剂量处于活跃状态。",
        "目前沒有記錄的劑量處於活躍狀態。",
    ),
    "what is active": ("当前活跃的剂量", "目前活躍的劑量"),
    "%@ and what is active": ("%@ 和当前活跃的剂量", "%@ 和目前活躍的劑量"),
    "Choose a second substance, or turn on Include What Is Active.": (
        "请选择第二种物质，或打开“包含当前活跃的剂量”。",
        "請選擇第二種物質，或開啟「包含目前活躍的劑量」。",
    ),
    "The tolerance model shows no shift.": ("耐受模型显示没有变化。", "耐受模型顯示沒有變化。"),
    "Tolerance model: %@ at about %lld%% of the naive response at a usual dose.": (
        "耐受模型：%@ 在常用剂量下的反应约为未耐受时的 %lld%%。",
        "耐受模型：%@ 在常用劑量下的反應約為未耐受時的 %lld%%。",
    ),
    "Interaction rules match %@ with %@, but are unlikely to matter at these doses and times.": (
        "相互作用规则匹配 %@ 与 %@，但在这些剂量和时间下不太可能产生影响。",
        "交互作用規則符合 %@ 與 %@，但在這些劑量和時間下不太可能產生影響。",
    ),
    "No interaction rule covers %@, so Piru has no data on it.": (
        "没有相互作用规则涵盖 %@，因此 Piru 没有相关数据。",
        "沒有交互作用規則涵蓋 %@，因此 Piru 沒有相關資料。",
    ),
    "No interaction rule matches %@ with %@.": (
        "没有相互作用规则匹配 %@ 与 %@。",
        "沒有交互作用規則符合 %@ 與 %@。",
    ),
    "Piru's catalog entry for %@.": ("Piru 目录中 %@ 的条目。", "Piru 目錄中 %@ 的條目。"),
    "Your Piru brief is ready.": ("你的 Piru 简报已准备好。", "你的 Piru 簡報已準備好。"),
    "Nothing was saved. Piru would log %@.": (
        "未保存任何内容。Piru 将会记录 %@。",
        "未儲存任何內容。Piru 將會記錄 %@。",
    ),
    "Saved a note to the session from %@.": (
        "已将备注保存到 %@ 开始的场次。",
        "已將備註儲存到 %@ 開始的場次。",
    ),
    "Piru is locked. Unlock Piru and run the shortcut again.": (
        "Piru 已锁定。请解锁 Piru 后重新运行快捷指令。",
        "Piru 已鎖定。請解鎖 Piru 後重新執行捷徑。",
    ),
    "Shortcuts may not read your journal. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的日记。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的日記。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read this. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取此内容。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取此內容。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read the substance catalog. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取物质目录。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取物質目錄。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read what is active now. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取当前活跃的剂量。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取目前活躍的劑量。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your history. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的历史记录。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的歷史記錄。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read the tolerance model. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取耐受模型。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取耐受模型。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your usage insights. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的使用洞察。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的使用洞察。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your notes. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的备注。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的備註。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your inventory. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的库存。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的庫存。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your vitals. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的生命体征。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的生命徵象。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Shortcuts may not read your places. Allow it in Piru under Settings ▸ AI & Agents.": (
        "快捷指令无权读取你的地点。请在 Piru 的“设置 ▸ AI 与智能体”中允许。",
        "捷徑無權讀取你的地點。請在 Piru 的「設定 ▸ AI 與代理程式」中允許。",
    ),
    "Piru answered many shortcuts in the last minute. Try again in a minute.": (
        "Piru 在过去一分钟内已应答了许多快捷指令。请一分钟后重试。",
        "Piru 在過去一分鐘內已回應了許多捷徑。請一分鐘後再試一次。",
    ),
    "Piru's catalog has no substance by that name.": (
        "Piru 的目录中没有这个名称的物质。",
        "Piru 的目錄中沒有這個名稱的物質。",
    ),
    "Piru could not answer with the values this shortcut gave it.": (
        "Piru 无法根据此快捷指令提供的值作答。",
        "Piru 無法根據此捷徑提供的值作答。",
    ),
    "Piru could not answer this shortcut.": ("Piru 无法应答此快捷指令。", "Piru 無法回應此捷徑。"),
    "A note needs text, a rating or an effect.": (
        "备注需要包含文字、评分或效应。",
        "備註需要包含文字、評分或效應。",
    ),
    "A note holds at most %lld characters.": (
        "一条备注最多 %lld 个字符。",
        "一則備註最多 %lld 個字元。",
    ),
    "%@ takes a whole number from %lld to %lld.": (
        "“%@”须为 %lld 到 %lld 之间的整数。",
        "「%@」須為 %lld 到 %lld 之間的整數。",
    ),
    "A note holds at most %lld effects.": (
        "一条备注最多包含 %lld 种效应。",
        "一則備註最多包含 %lld 種效應。",
    ),
    "Piru’s effect list has no “%@”.": (
        "Piru 的效应列表中没有“%@”。",
        "Piru 的效應清單中沒有「%@」。",
    ),
    "This device can’t add notes to that session.": (
        "此设备无法为该场次添加备注。",
        "此裝置無法為該場次新增備註。",
    ),
    # ws2: copy revisions and the Mac MCP server settings
    "^[%lld dose](inflect: true) active: %@.": (
        "%lld 份剂量正在起效：%@。",
        "%lld 份劑量正在起效：%@。",
    ),
    "^[%lld interaction warning](inflect: true) with %@. Strongest: %@.": (
        "与%2$@有 %1$lld 条相互作用警告。最高级别：%3$@。",
        "與%2$@有 %1$lld 則交互作用警告。最高級別：%3$@。",
    ),
    "^[%lld measured pharmacokinetic interaction](inflect: true) with %@.": (
        "与%2$@有 %1$lld 项实测的药代动力学相互作用。",
        "與%2$@有 %1$lld 項實測的藥物動力學交互作用。",
    ),
    "No sessions in the last ^[%lld day](inflect: true).": (
        "过去 %lld 天内没有场次。",
        "過去 %lld 天內沒有場次。",
    ),
    "^[%lld session](inflect: true) in the last ^[%lld day](inflect: true).": (
        "过去 %2$lld 天内有 %1$lld 个场次。",
        "過去 %2$lld 天內有 %1$lld 個場次。",
    ),
    "Shortcuts may read only the last ^[%lld day](inflect: true).": (
        "快捷指令只能读取过去 %lld 天。",
        "捷徑只能讀取過去 %lld 天。",
    ),
    "^[%lld dose](inflect: true) on ^[%lld day](inflect: true), ^[%lld substance](inflect: true).": (
        "%2$lld 天内共 %1$lld 份剂量，涉及 %3$lld 种物质。",
        "%2$lld 天內共 %1$lld 份劑量，涉及 %3$lld 種物質。",
    ),
    "Your Piru brief covers ^[%lld dose](inflect: true) in the last ^[%lld day](inflect: true).": (
        "你的 Piru 简报涵盖过去 %2$lld 天内的 %1$lld 份剂量。",
        "你的 Piru 簡報涵蓋過去 %2$lld 天內的 %1$lld 份劑量。",
    ),
    "Your history, up to ^[%lld day](inflect: true) back.": (
        "你的历史记录，最多回溯 %lld 天。",
        "你的歷史記錄，最多回溯 %lld 天。",
    ),
    "^[%lld Day](inflect: true)": ("%lld 天", "%lld 天"),
    "^[%lld agent change](inflect: true) waiting for approval": (
        "%lld 项智能体更改待批准",
        "%lld 項代理程式變更待核准",
    ),
    "Piru keeps the last ^[%lld call](inflect: true), on this device alone.": (
        "Piru 仅在此设备上保留最近 %lld 次调用。",
        "Piru 僅在此裝置上保留最近 %lld 次呼叫。",
    ),
    "the moment the agent asked": ("即智能体提出请求的时刻", "即代理程式提出請求的時刻"),
    "This session is larger than the server accepts.": (
        "此场次超出了服务器接受的大小。",
        "此場次超出了伺服器接受的大小。",
    ),
    "Removed ^[%lld day](inflect: true) after the last view": (
        "最后一次查看 %lld 天后移除",
        "最後一次檢視 %lld 天後移除",
    ),
    "Get a Piru brief: ${preset}": ("获取 Piru 简报：${preset}", "取得 Piru 簡報：${preset}"),
    "Piru opens at login once it is allowed in System Settings ▸ General ▸ Login Items & Extensions.": (
        "在“系统设置 ▸ 通用 ▸ 登录项与扩展”中允许后，Piru 会在登录时打开。",
        "在「系統設定 ▸ 一般 ▸ 登入項目與延伸功能」中允許後，Piru 會在登入時開啟。",
    ),
    "Open Login Items": ("打开“登录项与扩展”", "開啟「登入項目與延伸功能」"),
    "agents.shortcutsApp": ("快捷指令", "捷徑"),
    "The socket path is ^[%lld byte](inflect: true), longer than the 103 macOS allows.": (
        "套接字路径长 %lld 字节，超过了 macOS 允许的 103 字节。",
        "通訊端路徑長 %lld 位元組，超過了 macOS 允許的 103 位元組。",
    ),
    "MCP Server": ("MCP 服务器", "MCP 伺服器"),
    "Let Agents on This Mac Connect": (
        "允许这台 Mac 上的智能体连接",
        "允許這台 Mac 上的代理程式連線",
    ),
    "Claude, Codex and other MCP clients reach Piru through piru-mcp, which comes inside the app.": (
        "Claude、Codex 等 MCP 客户端通过 App 内置的 piru-mcp 连接 Piru。",
        "Claude、Codex 等 MCP 用戶端透過 App 內建的 piru-mcp 連接 Piru。",
    ),
    "Helper": ("辅助程序", "輔助程式"),
    "Each agent connects with the token Piru shows when you add it under Agents, and reads only what you allow it.": (
        "每个智能体都用你在下方“智能体”中添加它时 Piru 显示的令牌连接，且只能读取你允许的内容。",
        "每個代理程式都用你在下方「代理程式」中加入它時 Piru 顯示的權杖連線，且只能讀取你允許的內容。",
    ),
    "Also Answer over HTTP": ("同时通过 HTTP 应答", "同時透過 HTTP 回應"),
    "For clients that cannot start piru-mcp. Only apps on this Mac can reach it.": (
        "供无法启动 piru-mcp 的客户端使用。只有这台 Mac 上的 App 能访问。",
        "供無法啟動 piru-mcp 的用戶端使用。只有這台 Mac 上的 App 能存取。",
    ),
    "Port": ("端口", "連接埠"),
    "Choose a port from 1024 to 65535.": (
        "请选择 1024 到 65535 之间的端口。",
        "請選擇 1024 到 65535 之間的連接埠。",
    ),
    "Listening at http://127.0.0.1:%@/mcp": (
        "正在监听 http://127.0.0.1:%@/mcp",
        "正在監聽 http://127.0.0.1:%@/mcp",
    ),
    "Starting…": ("正在启动…", "正在啟動…"),
    "Not listening": ("未在监听", "未在監聽"),
    "Connect a Client": ("连接客户端", "連接用戶端"),
    "Replace PASTE_YOUR_PIRU_TOKEN with the token Piru showed when you made the grant.": (
        "将 PASTE_YOUR_PIRU_TOKEN 替换为你添加智能体时 Piru 显示的令牌。",
        "將 PASTE_YOUR_PIRU_TOKEN 替換為你新增代理程式時 Piru 顯示的權杖。",
    ),
    "Claude Desktop": ("Claude Desktop", "Claude Desktop"),
    "Claude Code": ("Claude Code", "Claude Code"),
    "Codex": ("Codex", "Codex"),
    "Other Clients": ("其他客户端", "其他用戶端"),
    "Other Clients over HTTP": ("通过 HTTP 连接的其他客户端", "透過 HTTP 連線的其他用戶端"),
    "Claude Code over HTTP": ("通过 HTTP 连接的 Claude Code", "透過 HTTP 連線的 Claude Code"),
    "Into claude_desktop_config.json": (
        "粘贴到 claude_desktop_config.json",
        "貼到 claude_desktop_config.json",
    ),
    "A command to run once in Terminal": (
        "在“终端”中运行一次的命令",
        "在「終端機」中執行一次的指令",
    ),
    "Into ~/.codex/config.toml": ("粘贴到 ~/.codex/config.toml", "貼到 ~/.codex/config.toml"),
    "JSON for the client's MCP settings": (
        "用于客户端 MCP 设置的 JSON",
        "用於用戶端 MCP 設定的 JSON",
    ),
    "Agents: off": ("智能体：已关闭", "代理程式：已關閉"),
    "Agents: starting…": ("智能体：正在启动…", "代理程式：正在啟動…"),
    "Agents: ready, none connected": ("智能体：已就绪，无连接", "代理程式：已就緒，無連線"),
    "Agents: %lld connected": ("智能体：已连接 %lld 个", "代理程式：已連線 %lld 個"),
    "Agents: not reachable": ("智能体：无法连接", "代理程式：無法連線"),
    "This build of Piru has no shared folder for agents. Reinstall Piru from its download.": (
        "此版本的 Piru 没有供智能体使用的共享文件夹。请用下载的安装包重新安装 Piru。",
        "此版本的 Piru 沒有供代理程式使用的共享資料夾。請從下載的檔案重新安裝 Piru。",
    ),
    "Another copy of Piru is already answering agents. Quit it, then turn this on again.": (
        "另一个 Piru 副本已在应答智能体。请先退出它，再重新打开此项。",
        "另一個 Piru 副本已在回應代理程式。請先結束它，再重新開啟此項。",
    ),
    "A file that is not Piru's sits where the socket goes. Piru leaves it alone; remove it to continue.": (
        "套接字所在的位置有一个不属于 Piru 的文件。Piru 不会动它；请将其移除后继续。",
        "通訊端所在的位置有一個不屬於 Piru 的檔案。Piru 不會動它；請將其移除後繼續。",
    ),
    "Port %@ is in use by another app. Choose another port.": (
        "端口 %@ 已被另一个 App 占用。请选择其他端口。",
        "連接埠 %@ 已被另一個 App 佔用。請選擇其他連接埠。",
    ),
    "Agents could not start: %@": ("智能体服务无法启动：%@", "代理程式服務無法啟動：%@"),
    # ws2: remote mode on the Mac (the tunnel settings, sign-in pages, a remote agent's footer)
    "Let Agents Elsewhere Sign In": ("允许其他电脑上的智能体登录", "允許其他電腦上的代理程式登入"),
    "Agents reach Piru through an https tunnel you run, such as Cloudflare Tunnel or Tailscale Funnel. Each sign-in waits for your yes in Piru.": (
        "智能体通过你运行的 https 隧道连接 Piru，例如 Cloudflare Tunnel 或 Tailscale Funnel。每次登录都要等你在 Piru 中同意。",
        "代理程式透過你執行的 https 通道連接 Piru，例如 Cloudflare Tunnel 或 Tailscale Funnel。每次登入都要等你在 Piru 中同意。",
    ),
    "Tunnel Address": ("隧道地址", "通道位址"),
    "Local Port": ("本地端口", "本機連接埠"),
    "Server Address": ("服务器地址", "伺服器位址"),
    "Point the tunnel at http://127.0.0.1:%@. Piru answers only requests made to the tunnel's address.": (
        "将隧道指向 http://127.0.0.1:%@。Piru 只应答发往隧道地址的请求。",
        "將通道指向 http://127.0.0.1:%@。Piru 只回應傳送到通道位址的請求。",
    ),
    "Answering at %@": ("正在通过 %@ 应答", "正在透過 %@ 回應"),
    "Waiting for the tunnel's address": ("正在等待隧道地址", "正在等待通道位址"),
    "The address starts with https://.": ("地址须以 https:// 开头。", "位址須以 https:// 開頭。"),
    "That is not a web address.": ("这不是网址。", "這不是網址。"),
    "Give the address alone, without a path such as /mcp.": (
        "只填写地址本身，不要带 /mcp 等路径。",
        "只填寫位址本身，不要加上 /mcp 等路徑。",
    ),
    "The address is the tunnel's public name, not this Mac's or an IP address.": (
        "地址应为隧道的公开名称，而不是这台 Mac 的名称或 IP 地址。",
        "位址應為通道的公開名稱，而不是這台 Mac 的名稱或 IP 位址。",
    ),
    "Signed in from %@. Remove it to sign it out; it can sign in again only when you approve it in Piru.": (
        "从 %@ 登录。移除此智能体即可将其登出；之后只有在你于 Piru 中批准后，它才能再次登录。",
        "從 %@ 登入。移除此代理程式即可將其登出；之後只有在你於 Piru 中核准後，它才能再次登入。",
    ),
    "Signed In": ("已登录", "已登入"),
    "You can close this tab.": ("你可以关闭此标签页。", "你可以關閉此分頁。"),
    "Sign-In Ended": ("登录已结束", "登入已結束"),
    "This sign-in is over. Start again from your agent.": (
        "此次登录已结束。请从你的智能体重新开始。",
        "此次登入已結束。請從你的代理程式重新開始。",
    ),
    "Wrong Browser": ("浏览器不匹配", "瀏覽器不符"),
    "Open this page in the browser that started the sign-in.": (
        "请在发起此次登录的浏览器中打开此页面。",
        "請在發起此次登入的瀏覽器中開啟此頁面。",
    ),
    "Too Many Sign-Ins": ("登录次数过多", "登入次數過多"),
    "Piru is refusing sign-ins for a minute. Try again shortly.": (
        "Piru 在接下来一分钟内会拒绝登录。请稍后重试。",
        "Piru 在接下來一分鐘內會拒絕登入。請稍後再試一次。",
    ),
    "Sign-In Refused": ("登录被拒绝", "登入遭拒"),
    "The sign-in request is malformed.": ("登录请求格式错误。", "登入請求格式錯誤。"),
    "The sign-in names no valid client: its client_id must be the https URL of its metadata document.": (
        "登录请求未指定有效的客户端：其 client_id 必须是其元数据文档的 https URL。",
        "登入請求未指定有效的用戶端：其 client_id 必須是其中繼資料文件的 https URL。",
    ),
    "The sign-in names no valid redirect_uri: it must be an https address, or a loopback one.": (
        "登录请求未指定有效的 redirect_uri：它必须是 https 地址或环回地址。",
        "登入請求未指定有效的 redirect_uri：它必須是 https 位址或回送位址。",
    ),
    "The client's metadata does not list this redirect_uri.": (
        "客户端的元数据未列出此 redirect_uri。",
        "用戶端的中繼資料未列出此 redirect_uri。",
    ),
    # ws2: remote sign-in by code (Mac) and the renamed-names warning on public links
    "Sign In an Agent": ("让智能体登录", "讓代理程式登入"),
    "Connect an Agent…": ("连接智能体…", "連接代理程式…"),
    "Ready for one sign-in until %@": ("%@ 前可接受一次登录", "%@ 前可接受一次登入"),
    "Piru accepts a sign-in only in the five minutes after you choose Connect an Agent.": (
        "只有在你选择“连接智能体”后的五分钟内，Piru 才会接受登录。",
        "只有在你選擇「連接代理程式」後的五分鐘內，Piru 才會接受登入。",
    ),
    "Approve a Sign-In": ("批准登录", "核准登入"),
    "Type the Code Your Browser Shows": ("输入浏览器显示的验证码", "輸入瀏覽器顯示的驗證碼"),
    "An agent's sign-in page shows a code. Typing it here picks the sign-in you started; Piru shows nothing about one you didn't.": (
        "智能体的登录页面会显示一个验证码。在此输入它，即可选中你发起的那次登录；对于不是你发起的登录，Piru 不会显示任何信息。",
        "代理程式的登入頁面會顯示一組驗證碼。在此輸入它，即可選取你發起的那次登入；對於不是你發起的登入，Piru 不會顯示任何資訊。",
    ),
    "That code matches no sign-in. ^[%lld try](inflect: true) left.": (
        "此验证码没有匹配的登录。还剩 %lld 次机会。",
        "此驗證碼沒有符合的登入。還剩 %lld 次機會。",
    ),
    "Too many wrong codes. Every waiting sign-in was declined; new ones can start in five minutes.": (
        "错误的验证码过多。所有等待中的登录均已被拒绝；五分钟后才能发起新的登录。",
        "錯誤的驗證碼過多。所有等待中的登入均已遭拒；五分鐘後才能發起新的登入。",
    ),
    "That sign-in ended before you approved it. Start it again from the agent.": (
        "此登录在你批准前已结束。请从智能体重新发起。",
        "此登入在你核准前已結束。請從代理程式重新發起。",
    ),
    "Decline": ("拒绝", "拒絕"),
    "An Agent Is Signing In": ("有智能体正在登录", "有代理程式正在登入"),
    "Open it from Piru in the menu bar, then type the code its page shows.": (
        "从菜单栏中的 Piru 打开此登录，然后输入登录页面显示的验证码。",
        "從選單列中的 Piru 開啟此登入，然後輸入登入頁面顯示的驗證碼。",
    ),
    "To let %@ (%@) in, type this code in Piru on your Mac. This page moves on by itself once you answer.": (
        "要让 %@（%@）登录，请在你 Mac 上的 Piru 中输入此验证码。你作出回应后，此页面会自动继续。",
        "要讓 %@（%@）登入，請在你 Mac 上的 Piru 中輸入此驗證碼。你回應後，此頁面會自動繼續。",
    ),
    "Approve in Piru": ("在 Piru 中批准", "在 Piru 中核准"),
    "Not Ready for a Sign-In": ("尚未准备好接受登录", "尚未準備好接受登入"),
    "In Piru on your Mac, open Settings ▸ AI & Agents, choose Connect an Agent, then start the sign-in again.": (
        "在你 Mac 上的 Piru 中打开“设置 ▸ AI 与智能体”，选择“连接智能体”，然后重新发起登录。",
        "在你 Mac 上的 Piru 中開啟「設定 ▸ AI 與代理程式」，選擇「連接代理程式」，然後重新發起登入。",
    ),
    "Too many wrong codes were typed in Piru. Try again in a few minutes.": (
        "在 Piru 中输入错误验证码的次数过多。请几分钟后重试。",
        "在 Piru 中輸入錯誤驗證碼的次數過多。請幾分鐘後再試一次。",
    ),
    "Piru could not get this agent's details. Try again from the agent.": (
        "Piru 无法获取此智能体的详细信息。请从智能体重试。",
        "Piru 無法取得此代理程式的詳細資訊。請從代理程式再試一次。",
    ),
    "^[%lld agent](inflect: true) waiting to sign in": (
        "%lld 个智能体待登录",
        "%lld 個代理程式待登入",
    ),
    "No Sign-In Waiting": ("没有等待中的登录", "沒有等待中的登入"),
    "An agent's sign-in lasts ten minutes. Start it again from the agent.": (
        "智能体的登录请求有效期为十分钟。请从智能体重新发起。",
        "代理程式的登入請求有效期為十分鐘。請從代理程式重新發起。",
    ),
    "^[%lld more agent](inflect: true) waiting to sign in after this one.": (
        "此后还有 %lld 个智能体等待登录。",
        "此後還有 %lld 個代理程式等待登入。",
    ),
    "Agent": ("智能体", "代理程式"),
    "Signing In From": ("登录来源", "登入來源"),
    "Answers Go To": ("应答发往", "回應傳送至"),
    "An Agent Wants to Connect": ("有智能体想要连接", "有代理程式想要連接"),
    "Its answer goes to an app on the computer that started the sign-in. Approve only if you started it yourself, just now.": (
        "应答会发往发起此登录的那台电脑上的某个 App。只有在此登录是你自己刚刚发起的时，才批准。",
        "回應會傳送至發起此登入的那台電腦上的某個 App。只有在此登入是你自己剛剛發起的時，才核准。",
    ),
    "Approve only if you started this sign-in yourself, just now, from %@.": (
        "只有在此登录是你自己刚刚从 %@ 发起的时，才批准。",
        "只有在此登入是你自己剛剛從 %@ 發起的時，才核准。",
    ),
    "It changes nothing in your journal. You can change what it reads, or remove it, in Settings ▸ AI & Agents.": (
        "它不会更改你日记中的任何内容。你可以在“设置 ▸ AI 与智能体”中更改它可读取的内容，或将其移除。",
        "它不會變更你日記中的任何內容。你可以在「設定 ▸ AI 與代理程式」中變更它可讀取的內容，或將其移除。",
    ),
    "Connect %@?": ("要连接 %@ 吗？", "要連接 %@ 嗎？"),
    "Names appear as they do in your journal, renamed ones included. A renamed substance still shows its effect curve and dose times.": (
        "名称与你日记中的显示一致，包括重命名过的名称。重命名的物质仍会显示其效应曲线和剂量时间。",
        "名稱與你日記中的顯示一致，包括重新命名過的名稱。重新命名的物質仍會顯示其效應曲線和劑量時間。",
    ),
    "By Dose": ("按剂量", "按劑量"),
    "Own Peak": ("各自峰值", "各自峰值"),
    "Curves compare across substances: a heavy dose of one stands taller than a light dose of another.": (
        "曲线可跨物质比较：一种物质的大剂量会比另一种的小剂量更高。",
        "曲線可跨物質比較：一種物質的大劑量會比另一種的小劑量更高。",
    ),
    "Each substance's highest point reaches the top, so every curve reads against itself.": (
        "每种物质的最高点都触及顶部，每条曲线都以自身为参照。",
        "每種物質的最高點都觸及頂部，每條曲線都以自身為參照。",
    ),
    "Session Curve Heights": ("场次曲线高度", "場次曲線高度"),
    "Full Screen": ("全屏", "全螢幕"),
    "Repeated Doses": ("重复剂量", "重複劑量"),
    "Each Dose": ("每剂单独", "每劑單獨"),
    "Combined": ("合并", "合併"),
    "Heights": ("高度", "高度"),
    "Title": ("标题", "標題"),
    "Graph Options": ("图表选项", "圖表選項"),
    "Clear Reading": ("清除读数", "清除讀數"),
    "Touch the graph to read it at that moment. Pinch to zoom.": (
        "触摸图表即可读取该时刻的数值。双指缩放。",
        "觸碰圖表即可讀取該時刻的數值。雙指縮放。",
    ),
    "Zoom Out": ("缩小", "縮小"),
    "Zoom In": ("放大", "放大"),
    "Position": ("位置", "位置"),
    # Journal Tools (Settings ▸ Devices & Backup)
    "Journal Tools": ("日记工具", "日記工具"),
    "Duplicates, units, times, moving and splitting out entries": (
        "重复项、单位、时间，以及移动和拆出记录",
        "重複項、單位、時間，以及移動和拆出記錄",
    ),
    "Based on piru-tools by lammersbjorn.": (
        "基于 lammersbjorn 的 piru-tools。",
        "基於 lammersbjorn 的 piru-tools。",
    ),
    "Journal Tools in Devices & Backup, based on piru-tools. Copyright © 2026 lammersbjorn.": (
        "“设备与备份”中的日记工具，基于 piru-tools。版权所有 © 2026 lammersbjorn。",
        "「裝置與備份」中的日記工具，基於 piru-tools。版權所有 © 2026 lammersbjorn。",
    ),
    "A shortcut can replace only this device's own profile. Choose Merge, or replace this profile's journal in Piru, under Devices & Backup.": (
        "快捷指令只能替换本设备自己的个人资料。请选择“合并”，或在 Piru 的“设备与备份”中替换此个人资料的日记。",
        "捷徑只能取代本裝置自己的個人檔案。請選擇「合併」，或在 Piru 的「裝置與備份」中取代此個人檔案的日記。",
    ),
    "Before a Journal Tool": ("使用日记工具前", "使用日記工具前"),
    "Check Journal": ("检查日记", "檢查日記"),
    "Dates": ("日期", "日期"),
    "No problems found": ("未发现问题", "未發現問題"),
    "Extra copies of ^[%lld entry](inflect: true)": (
        "%lld 条记录有多余副本",
        "%lld 筆記錄有多餘副本",
    ),
    "The same dose within 60 seconds of another, µg and μg read as one.": (
        "与另一条相隔 60 秒以内的相同剂量，µg 和 μg 视为同一单位。",
        "與另一筆相隔 60 秒以內的相同劑量，µg 和 μg 視為同一單位。",
    ),
    "Units a substance was rarely logged in.": (
        "某种物质很少使用的记录单位。",
        "某種物質很少使用的記錄單位。",
    ),
    "Some entries write µ as the micro sign, others as the Greek letter μ.": (
        "有些记录用微符号 µ，另一些用希腊字母 μ。",
        "有些記錄用微符號 µ，另一些用希臘字母 μ。",
    ),
    "Names neither the library nor your custom substances know.": (
        "物质库和你的自定义物质中都没有的名称。",
        "物質庫和你的自訂物質中都沒有的名稱。",
    ),
    "Exact Duplicates": ("完全重复", "完全重複"),
    "Near Duplicates": ("近似重复", "近似重複"),
    "More Than a Day Ahead": ("超过一天之后", "超過一天之後"),
    "Amount of 0": ("用量为 0", "用量為 0"),
    "Negative Amounts": ("负数用量", "負數用量"),
    "Unusual Units": ("少见单位", "少見單位"),
    "Two Spellings of µg": ("µg 的两种写法", "µg 的兩種寫法"),
    "Unknown Substances": ("未知物质", "未知物質"),
    "Sessions Over 24 Hours": ("超过 24 小时的场次", "超過 24 小時的場次"),
    "Empty Sessions": ("空场次", "空場次"),
    "Remove Duplicates": ("移除重复项", "移除重複項"),
    "Move to Another Substance": ("移到另一种物质", "移到另一種物質"),
    "Fix Units": ("修正单位", "修正單位"),
    "Shift Times": ("调整时间", "調整時間"),
    "Split Out": ("拆出", "拆出"),
    "Keep one copy of each entry logged twice.": (
        "每条重复记录只保留一份。",
        "每筆重複記錄只保留一份。",
    ),
    "Move entries logged under one name to another.": (
        "把以某个名称记录的条目移到另一个名称下。",
        "把以某個名稱記錄的項目移到另一個名稱下。",
    ),
    "Convert between µg, mg and g, or rename a unit.": (
        "在 µg、mg 和 g 之间换算，或重命名单位。",
        "在 µg、mg 和 g 之間換算，或重新命名單位。",
    ),
    "Move entries earlier, later or to another day.": (
        "把记录提前、延后或移到另一天。",
        "把記錄提前、延後或移到另一天。",
    ),
    "Save entries to a backup file of their own, then remove them if you want.": (
        "把记录存入单独的备份文件，需要时再把它们移除。",
        "把記錄存入單獨的備份檔案，需要時再把它們移除。",
    ),
    "Only Some Dates": ("仅限部分日期", "僅限部分日期"),
    "Before any change, Piru saves a copy of your journal to Saved Copies.": (
        "每次更改前，Piru 都会把日记的副本保存到“已保存的副本”。",
        "每次變更前，Piru 都會把日記的副本儲存到「已儲存的副本」。",
    ),
    "Nothing Changed": ("未作更改", "未作變更"),
    "A copy of your journal from before is in Saved Copies.": (
        "更改前的日记副本在“已保存的副本”中。",
        "變更前的日記副本在「已儲存的副本」中。",
    ),
    "Piru couldn't save a copy of your journal first, so nothing changed.": (
        "Piru 没能先保存日记的副本，所以没有作任何更改。",
        "Piru 沒能先儲存日記的副本，所以沒有作任何變更。",
    ),
    "Include Near Duplicates": ("包含近似重复", "包含近似重複"),
    "Remove Empty Sessions": ("移除空场次", "移除空場次"),
    "Copies to Remove": ("要移除的副本", "要移除的副本"),
    "Can't Change Here": ("无法在此更改", "無法在此變更"),
    "The copy that stays is the one in the larger session, else the earliest.": (
        "保留的是所在场次较大的那份，否则保留最早的那份。",
        "保留的是所在場次較大的那份，否則保留最早的那份。",
    ),
    "Remove ^[%lld Entry](inflect: true)": ("移除 %lld 条记录", "移除 %lld 筆記錄"),
    "Will Match Another Entry": ("将与另一条记录相同", "將與另一筆記錄相同"),
    "Entries to Move": ("要移动的记录", "要移動的記錄"),
    "Move ^[%lld Entry](inflect: true)": ("移动 %lld 条记录", "移動 %lld 筆記錄"),
    "Also Move": ("一并移动", "一併移動"),
    "Favorites and Quick Log Doses": ("收藏和快捷记录剂量", "收藏和快捷記錄劑量"),
    "Every favorite, med and inventory item of the substance moves, whatever dates you chose.": (
        "无论选了哪些日期，这种物质的所有收藏、用药和库存都会一并移动。",
        "無論選了哪些日期，這種物質的所有收藏、用藥和庫存都會一併移動。",
    ),
    "Left As They Are": ("保持不变", "保持不變"),
    "Entries to Change": ("要更改的记录", "要變更的記錄"),
    "Entries already in that unit, units that don't convert, unknown doses, doses logged by volume and entries this device can't change stay as they are.": (
        "已是该单位的记录、无法换算的单位、未知剂量、按体积记录的剂量，以及这台设备无法更改的记录，都保持不变。",
        "已是該單位的記錄、無法換算的單位、未知劑量、按體積記錄的劑量，以及這台裝置無法變更的記錄，都保持不變。",
    ),
    "Change ^[%lld Entry](inflect: true)": ("更改 %lld 条记录", "變更 %lld 筆記錄"),
    "Convert": ("换算", "換算"),
    "Rename Unit": ("重命名单位", "重新命名單位"),
    "New Unit": ("新单位", "新單位"),
    "Multiply By": ("乘以", "乘以"),
    "Converts within one kind of unit: µg, mg and g, or mL.": (
        "只在同一类单位内换算：µg、mg 和 g，或 mL。",
        "只在同一類單位內換算：µg、mg 和 g，或 mL。",
    ),
    "Writes the new unit and multiplies each amount, 1 leaving it as it is.": (
        "写入新单位并把每个用量乘以该数，填 1 则用量不变。",
        "寫入新單位並把每個用量乘以該數，填 1 則用量不變。",
    ),
    "Before 1970 or After 2100": ("早于 1970 年或晚于 2100 年", "早於 1970 年或晚於 2100 年"),
    "More Than an Hour Ahead": ("超过一小时之后", "超過一小時之後"),
    "Entries can't move before 1970 or after 2100. Choose fewer entries or a smaller shift.": (
        "记录不能移到 1970 年之前或 2100 年之后。请选择较少的记录或较小的偏移。",
        "記錄不能移到 1970 年之前或 2100 年之後。請選擇較少的記錄或較小的位移。",
    ),
    "Entries stay in their sessions.": ("记录留在原来的场次中。", "記錄留在原來的場次中。"),
    "Shift By": ("按时长偏移", "按時長位移"),
    "Move to Date": ("移到日期", "移到日期"),
    "Direction": ("方向", "方向"),
    "Later": ("延后", "延後"),
    "Earlier": ("提前", "提前"),
    "Move Session Notes Too": ("同时移动场次笔记", "同時移動場次筆記"),
    "The earliest entry moves to this day and the rest keep their distance from it, each at the same time on the clock.": (
        "最早的记录移到这一天，其余记录与它保持原有间隔，各自的钟点不变。",
        "最早的記錄移到這一天，其餘記錄與它保持原有間隔，各自的鐘點不變。",
    ),
    "Export ^[%lld Entry](inflect: true)": ("导出 %lld 条记录", "匯出 %lld 筆記錄"),
    "Remove ^[%lld Entry](inflect: true) From This Journal": (
        "从此日记中移除 %lld 条记录",
        "從此日記中移除 %lld 筆記錄",
    ),
    "They're in the file you saved. Sessions left empty are removed with them.": (
        "它们已在你保存的文件中。变空的场次会一并移除。",
        "它們已在你儲存的檔案中。變空的場次會一併移除。",
    ),
    "Whole Sessions": ("完整场次", "完整場次"),
    "Partial Sessions": ("部分场次", "部分場次"),
    "Include Custom Substances": ("包含自定义物质", "包含自訂物質"),
    "In the File": ("文件中的内容", "檔案中的內容"),
    "A whole session keeps its title, notes and check-ins. A partial one carries only the chosen entries.": (
        "完整的场次保留标题、笔记和状态确认。部分场次只带上所选的记录。",
        "完整的場次保留標題、筆記和狀態確認。部分場次只帶上所選的記錄。",
    ),
    # Two-axis regulatory status & dynamic machine-translation attribution
    "Prohibited": ("禁止", "禁止"),
    "Analog ban": ("类似物管制", "類似物管制"),
    "Decriminalized": ("非罪化", "除罪化"),
    "Precursor": ("前体", "前驅物"),
    "Unscheduled": ("未列管", "未列管"),
    "Precursor controlled": ("受管制前体", "受管制前驅物"),
    "Covered by analog law": ("受类似物法规管制", "受類似物法規管制"),
    "Regulatory Status": ("监管状态", "法規狀態"),
    "regulatory": ("监管信息", "法規資訊"),
    "Machine-translated from %@": ("由 %@ 机器翻译", "由 %@ 機器翻譯"),
    "Make Piru fit your routine": ("让 Piru 贴合你的日常", "讓 Piru 貼合你的日常"),
    "Change any of this later in Settings.": (
        "这些都可以稍后在“设置”中更改。",
        "這些都可以稍後在「設定」中更改。",
    ),
    "Share sessions with friends": ("与朋友分享场次", "與朋友分享場次"),
    "See each other's timelines side by side.": (
        "并排查看彼此的时间轴。",
        "並排查看彼此的時間軸。",
    ),
    "Classic Piru": ("经典 Piru", "經典 Piru"),
    "Dark Instrument": ("深色仪表", "深色儀表"),
    "Rose, light or dark with your phone.": (
        "玫瑰色，随手机切换浅色或深色。",
        "玫瑰色，隨手機切換淺色或深色。",
    ),
    "Neutral graphite, always dark.": ("中性石墨色，始终为深色。", "中性石墨色，始終為深色。"),
    "Preview Piru": ("预览 Piru", "預覽 Piru"),
    "Skip to Empty Journal": ("跳过，使用空白日记", "跳過，使用空白日記"),
    "Sessions in the demo journal can't be shared.": (
        "演示日记中的场次无法分享。",
        "示範日記中的場次無法分享。",
    ),
    "Opens in Your Journal": ("将在你的日记中打开", "將在你的日記中開啟"),
    "Settings, custom substances, profiles, sync, sharing and imports change your own journal, not the demo.": (
        "设置、自定义物质、个人资料、同步、共享和导入更改的是你自己的日记，而不是演示日记。",
        "設定、自訂物質、個人檔案、同步、共享和匯入更改的是你自己的日記，而不是示範日記。",
    ),
    "Start My Journal": ("开始我的日记", "開始我的日記"),
    "Log anything in one tap": ("轻点一下，记录任何内容", "點一下，記錄任何內容"),
    "Search by name or brand": ("按名称或品牌搜索", "依名稱或品牌搜尋"),
    "Dose, time and context": ("剂量、时间与情境", "劑量、時間與情境"),
    "Or scan the box": ("或者扫描药盒", "或者掃描藥盒"),
    "Read the journal your way": ("按你的方式查看日记", "依你的方式查看日記"),
    "Tools for what you take": ("针对你所用物质的工具", "針對你所用物質的工具"),
    "Find anything": ("查找任何内容", "尋找任何內容"),
    "Tap + on any tab to record a medication, a supplement or a drink.": (
        "在任意标签页轻点 +，即可记录药物、膳食补充剂或饮品。",
        "在任一分頁點一下 +，即可記錄藥物、膳食補充劑或飲品。",
    ),
    "Type a few letters of a name or a brand. The demo typed one for you.": (
        "输入名称或品牌的几个字。演示已经替你输入了一个。",
        "輸入名稱或品牌的幾個字。示範已經替你輸入了一個。",
    ),
    "Set the amount and the time, and note food or tags. Stage several to log them together.": (
        "设置剂量和时间，并注明饮食或标签。暂存几条后可一起记录。",
        "設定劑量和時間，並註明飲食或標籤。暫存幾筆後可一起記錄。",
    ),
    "Point the camera at a medication box and Piru reads the name and strength.": (
        "将相机对准药盒，Piru 会读出名称和规格。",
        "將相機對準藥盒，Piru 會讀出名稱和規格。",
    ),
    "Show it as a timeline, by day or grouped by substance, and jump to any date.": (
        "可按时间轴、按天或按物质分组显示，还能跳转到任意日期。",
        "可依時間軸、依天或依物質分組顯示，還能跳到任一日期。",
    ),
    "The box on the left of the bar opens Inventory.": (
        "底部栏左侧的盒子按钮可打开“库存”。",
        "底部工具列左側的盒子按鈕可開啟「庫存」。",
    ),
    "Interactions, inventory, half-lives and more. Friends you share sessions with are in Settings ▸ Sharing.": (
        "相互作用、库存、半衰期等。与你分享场次的朋友在“设置 ▸ 共享”中。",
        "交互作用、庫存、半衰期等。與你分享場次的朋友在「設定 ▸ 共享」中。",
    ),
    "Interactions, inventory, half-lives and more, all working from your own journal.": (
        "相互作用、库存、半衰期等，全都基于你自己的日记。",
        "交互作用、庫存、半衰期等，全都根據你自己的日記。",
    ),
    "Look up any substance in the library, or any entry in your journal.": (
        "在物质库中查找任何物质，或在日记中查找任何记录。",
        "在物質庫中查找任何物質，或在日記中查找任何記錄。",
    ),
    "Demo journal · %lld of %lld": ("演示日记 · %lld/%lld", "示範日記 · %lld/%lld"),
    "Skip the tour and start my journal": ("跳过导览，开始我的日记", "跳過導覽，開始我的日記"),
    "Explore Demo": ("继续浏览演示", "繼續瀏覽示範"),
    "Demo Mode": ("演示模式", "示範模式"),
    "Replay Tour": ("重新观看导览", "重新觀看導覽"),
    "A five-hour focus block with no afternoon crash.": (
        "连续专注五小时，下午也没有突然垮掉。",
        "連續專注五小時，下午也沒有突然垮掉。",
    ),
    "Clear head all morning, resting heart rate steady.": (
        "整个上午头脑清醒，静息心率平稳。",
        "整個上午頭腦清醒，休息心率平穩。",
    ),
    "Compare this quarter's bloodwork with the last one.": (
        "把这个季度的验血结果和上次对比一下。",
        "把這一季的抽血結果和上次比較一下。",
    ),
    "Energy stayed even all five days between injections.": (
        "两次注射之间的五天里，精力一直很平稳。",
        "兩次注射之間的五天裡，精力一直很平穩。",
    ),
    "Focus holds until 4 PM on 36 mg. Should we stay at this dose?": (
        "36 mg 时专注能维持到下午 4 点。要继续用这个剂量吗？",
        "36 mg 時專注能維持到下午 4 點。要繼續用這個劑量嗎？",
    ),
    "No caffeine after 1 PM and resting heart rate stayed flat.": (
        "下午 1 点后没碰咖啡因，静息心率也没有上升。",
        "下午 1 點後沒碰咖啡因，休息心率也沒有上升。",
    ),
    "Progesterone before bed keeps sleep steady.": (
        "睡前用黄体酮，睡眠保持稳定。",
        "睡前用黃體酮，睡眠保持穩定。",
    ),
    "Short sleep. The morning took longer to clear.": (
        "睡得少。早上过了更久才清醒。",
        "睡得少。早上過了比較久才清醒。",
    ),
    "Starting deep work was easier before noon.": (
        "中午前更容易进入深度工作。",
        "中午前比較容易進入深度工作。",
    ),
    "Steady focus through early afternoon.": (
        "专注稳定，一直持续到下午早些时候。",
        "專注穩定，一直持續到下午稍早。",
    ),
    "The afternoon espresso pushed sleep back a little.": (
        "下午那杯浓缩咖啡让入睡推迟了一点。",
        "下午那杯濃縮咖啡讓入睡延後了一點。",
    ),
    "Took it late with extra coffee. Scattered after 2 PM.": (
        "药吃晚了，又多喝了咖啡。下午 2 点后注意力涣散。",
        "藥吃晚了，又多喝了咖啡。下午 2 點後注意力渙散。",
    ),
    "Trough estradiol is 184 pg/mL. Keep 4 mg every 5 days?": (
        "雌二醇谷值为 184 pg/mL。继续每 5 天 4 mg 吗？",
        "雌二醇谷值為 184 pg/mL。繼續每 5 天 4 mg 嗎？",
    ),
    "Your journal, read back": ("回看你的日记", "回顧你的日記"),
    "What Changed? sets two stretches of your diary side by side, so a shift in a rating is easy to see.": (
        "“有什么变化？”把手账里的两段时间并排放在一起，评分的变化一眼就能看出。",
        "「有什麼變化？」把手帳裡的兩段時間並排呈現，評分的變化一眼就能看出。",
    ),
    "7-Day Effects models the last week from your log: each day's effects, tolerance and sleep.": (
        "“7 天效应”根据你的记录模拟最近一周：每天的效应、耐受性和睡眠。",
        "「7 天效應」根據你的紀錄模擬最近一週：每天的效應、耐受性和睡眠。",
    ),
    "Hormone Levels models where your levels sit between doses.": (
        "“激素水平”模拟两次用药之间你的激素水平处于什么位置。",
        "「荷爾蒙濃度」模擬兩次用藥之間你的濃度落在哪裡。",
    ),
    "In Your Body models what is active right now and how it fades.": (
        "“体内”模拟此刻仍在起作用的内容，以及它如何逐渐消退。",
        "「體內」模擬此刻仍在作用的內容，以及它如何逐漸消退。",
    ),
    # Piru Pro
    "Piru Pro": ("Piru Pro", "Piru Pro"),
    "Pro": ("Pro", "Pro"),
    "Founder": ("创始版", "創始版"),
    "%@: %@ logged %@": (
        "%1$@：%3$@记录了 %2$@",
        "%1$@：%3$@記錄了 %2$@",
    ),
    "%@: logged %@": (
        "%1$@：%2$@已记录",
        "%1$@：%2$@已記錄",
    ),
    "Curves fitted to you": (
        "为你校准的曲线",
        "為你校準的曲線",
    ),
    "Your last 7 days as one curve": (
        "把最近 7 天连成一条曲线",
        "把最近 7 天連成一條曲線",
    ),
    "Keep comparing your weeks": (
        "继续对比每一周",
        "繼續對比每一週",
    ),
    "One page for your appointment": (
        "一页带去就诊",
        "一頁帶去就診",
    ),
    "A link anyone can open": (
        "任何人都能打开的链接",
        "任何人都能打開的連結",
    ),
    "The whole wardrobe": (
        "整个衣橱",
        "整個衣櫥",
    ),
    "A place for Piru": (
        "给 Piru 一个去处",
        "給 Piru 一個去處",
    ),
    "Piru in another color": (
        "换个颜色的 Piru",
        "換個顏色的 Piru",
    ),
    "Your first compared week is free. Piru Pro compares every week after it, 4 weeks at a time, and everything since your last appointment.": (
        "第一次周对比是免费的。Piru Pro 可以对比之后的每一周、一次对比 4 周，以及上次就诊以来的全部。",
        "第一次週對比是免費的。Piru Pro 可以對比之後的每一週、一次對比 4 週，以及上次就診以來的全部。",
    ),
    "Because you were here before Piru Pro, it is open to you until %@, with no sign-up and no billing.": (
        "因为你在 Piru Pro 推出前就已加入，Piru Pro 将为你开放至 %@，无需注册，也不会扣费。",
        "因為你在 Piru Pro 推出前就已加入，Piru Pro 將為你開放至 %@，無需註冊，也不會扣款。",
    ),
    "Curves fitted to your check-ins": (
        "根据你的状态打卡校准的曲线",
        "根據你的狀態打卡校準的曲線",
    ),
    "Thank you for being here early. Everything that was free before Piru Pro is still free, and the Founder icon stays yours.": (
        "感谢你从早期起就支持 Piru。Piru Pro 推出前免费的一切依然免费，创始版图标也永久归你。",
        "感謝你從早期起就支持 Piru。Piru Pro 推出前免費的一切依然免費，創始版圖示也永久歸你。",
    ),
    "7-Day Effects, longer comparisons, the appointment summary, and fitted curves are part of Piru Pro again. Nothing you logged or wrote is gone.": (
        "「7 天效应」、更长的对比、就诊摘要和校准曲线重新归入 Piru Pro。你记录和写下的内容都还在。",
        "「7 天效應」、更長的對比、就診摘要和校準曲線重新歸入 Piru Pro。你記錄和寫下的內容都還在。",
    ),
    "See Piru Pro": (
        "查看 Piru Pro",
        "查看 Piru Pro",
    ),
    "Trying on %@. With Piru Pro, pages to go: %lld": (
        "正在试穿%@。拥有 Piru Pro 后还差 %lld 页。",
        "正在試穿%@。擁有 Piru Pro 後還差 %lld 頁。",
    ),
    "14 days free": (
        "免费 14 天",
        "免費 14 天",
    ),
    "30 days of Piru Pro free": (
        "免费使用 30 天 Piru Pro",
        "免費使用 30 天 Piru Pro",
    ),
    "4 Weeks and Since Appointment in What Changed?": (
        "“有什么变化？”里的“4 周”和“就诊以来”",
        "「有什麼變化？」裡的「4 週」和「就診以來」",
    ),
    "4 scenes behind Piru: Garden, Rainy Night, Stars, and Reading Room. They come with Everything, Forever.": (
        "Piru 身后的 4 个场景：花园、雨夜、星空和书房。它们包含在“全部内容，永久拥有”里。",
        "Piru 身後的 4 個場景：花園、雨夜、星空和書房。它們包含在「全部內容，永久擁有」裡。",
    ),
    "7-Day Effects in Insights": (
        "“洞察”里的 7 天效应",
        "「洞察」裡的 7 天效應",
    ),
    "7-Day Effects, longer comparisons, the appointment summary, fitted curves, and the whole wardrobe now need Piru Pro. Nothing you logged or wrote is gone.": (
        "7 天效应、更长的对比、就诊摘要、校准曲线和整个衣橱现在需要 Piru Pro。你记录和写下的内容都还在。",
        "7 天效應、更長的對比、就診摘要、校準曲線和整個衣櫥現在需要 Piru Pro。你記錄和寫下的內容都還在。",
    ),
    "8 more colors for Piru on your Home Screen. They come with Everything, Forever.": (
        "主屏幕上的 Piru 还有 8 种颜色。它们包含在“全部内容，永久拥有”里。",
        "主畫面上的 Piru 還有 8 種顏色。它們包含在「全部內容，永久擁有」裡。",
    ),
    "8 more colors for Piru on your Home Screen.": (
        "主屏幕上的 Piru 还有 8 种颜色。",
        "主畫面上的 Piru 還有 8 種顏色。",
    ),
    "A PDF with your questions, what changed, and your diary notes since the last visit. You choose what goes in.": (
        "一份 PDF，包含你的问题、有什么变化，以及上次就诊以来的日记笔记。放哪些内容由你决定。",
        "一份 PDF，包含你的問題、有什麼變化，以及上次就診以來的日記筆記。放哪些內容由你決定。",
    ),
    "A one-page summary in Next Appointment": (
        "“下次就诊”里的一页摘要",
        "「下次就診」裡的一頁摘要",
    ),
    "Buy a skin once. It is yours to keep. Everything, Forever includes every skin.": (
        "皮肤买一次，永久归你。“全部内容，永久拥有”包含所有皮肤。",
        "皮膚買一次，永久歸你。「全部內容，永久擁有」包含所有皮膚。",
    ),
    "Buy for %@": (
        "以 %@ 购买",
        "以 %@ 購買",
    ),
    "Check your connection. Then try again.": (
        "请检查网络连接，然后重试。",
        "請檢查網路連線，然後重試。",
    ),
    "Compare 4 weeks or everything since your last visit. Export a one-page summary.": (
        "对比 4 周，或上次就诊以来的全部内容。导出一页摘要。",
        "對比 4 週，或上次就診以來的全部內容。匯出一頁摘要。",
    ),
    "Compare 4 weeks with the 4 weeks before. Or compare everything since your last appointment.": (
        "把 4 周和之前的 4 周对比。或者对比上次就诊以来的全部内容。",
        "把 4 週和之前的 4 週對比。或者對比上次就診以來的全部內容。",
    ),
    "Compare longer stretches": (
        "对比更长的时段",
        "對比更長的時段",
    ),
    "Curves fitted to you, 7-Day Effects, comparisons, and Everything, Forever": (
        "为你校准的曲线、7 天效应、对比和“全部内容，永久拥有”",
        "為你校準的曲線、7 天效應、對比和「全部內容，永久擁有」",
    ),
    "Curves fitted to you, 7-Day Effects, longer comparisons, and an appointment summary.": (
        "为你校准的曲线、7 天效应、更长的对比和就诊摘要。",
        "為你校準的曲線、7 天效應、更長的對比和就診摘要。",
    ),
    "Effect curves and Sleep Horizon follow your check-ins and Apple Health.": (
        "效应曲线和预计入睡时间会依据你的签到和 Apple 健康。",
        "效應曲線和預計入睡時間會依據你的簽到和 Apple 健康。",
    ),
    "Every Piru Pro feature. You pay once.": (
        "Piru Pro 的全部功能。只需付一次。",
        "Piru Pro 的全部功能。只需付一次。",
    ),
    "Every app icon": (
        "所有 App 图标",
        "所有 App 圖示",
    ),
    "Every piece in every color. Save outfits under a name.": (
        "每件单品的每种颜色。给搭配取名保存。",
        "每件單品的每種顏色。給搭配取名儲存。",
    ),
    "Every scene": (
        "所有场景",
        "所有場景",
    ),
    "Every skin in the shop. New skins are included.": (
        "商店里的所有皮肤。新皮肤也包含在内。",
        "商店裡的所有皮膚。新皮膚也包含在內。",
    ),
    "Every skin": (
        "所有皮肤",
        "所有皮膚",
    ),
    "Every wardrobe piece in every color": (
        "衣橱里每件单品的每种颜色",
        "衣櫥裡每件單品的每種顏色",
    ),
    "Every wardrobe piece in every color. Save your outfits.": (
        "衣橱里每件单品的每种颜色。保存你的搭配。",
        "衣櫥裡每件單品的每種顏色。儲存你的搭配。",
    ),
    "Family Sharing": (
        "家人共享",
        "家人共享",
    ),
    "Free for 14 days. Then %@ a year.": (
        "免费 14 天。之后每年 %@。",
        "免費 14 天。之後每年 %@。",
    ),
    "Free for you for ^[%lld more day](inflect: true).": (
        "你还可以免费使用 %lld 天。",
        "你還可以免費使用 %lld 天。",
    ),
    "Garden, Rainy Night, Stars, and Reading Room behind Piru.": (
        "Piru 身后的花园、雨夜、星空和书房。",
        "Piru 身後的花園、雨夜、星空和書房。",
    ),
    "Hosted links need Piru Pro. Opening a link is always free. Your own relay is free too.": (
        "托管链接需要 Piru Pro。打开链接一直免费。你自己的中继也免费。",
        "託管連結需要 Piru Pro。開啟連結一直免費。你自己的中繼也免費。",
    ),
    "Logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups stay free.": (
        "记录、曲线、相互作用、耐受、预计入睡时间、提醒、同步和备份都保持免费。",
        "記錄、曲線、交互作用、耐受、預計入睡時間、提醒、同步和備份都保持免費。",
    ),
    "Mood, Focus, and Body across the whole week. Each day carries into the next.": (
        "心情、专注和躯体贯穿整周。每一天都延续到下一天。",
        "心情、專注和軀體貫穿整週。每一天都延續到下一天。",
    ),
    "Mood, Focus, and Body across your last 7 days.": (
        "最近 7 天的心情、专注和躯体。",
        "最近 7 天的心情、專注和軀體。",
    ),
    "Pay once": (
        "付一次",
        "付一次",
    ),
    "Piru Pro for good": (
        "永久使用 Piru Pro",
        "永久使用 Piru Pro",
    ),
    "Piru Pro is free for you for 30 days.": (
        "你可以免费使用 Piru Pro 30 天。",
        "你可以免費使用 Piru Pro 30 天。",
    ),
    "Piru Pro is free for you for ^[%lld more day](inflect: true).": (
        "你还可以免费使用 Piru Pro %lld 天。",
        "你還可以免費使用 Piru Pro %lld 天。",
    ),
    "Piru Pro is free for you until %@.": (
        "你可以免费使用 Piru Pro 到 %@。",
        "你可以免費使用 Piru Pro 到 %@。",
    ),
    "Piru Pro shows more of your journal at once. It also fits your curves to you.": (
        "Piru Pro 一次展示更多日志内容。它还会按你来校准曲线。",
        "Piru Pro 一次顯示更多日誌內容。它還會按你來校準曲線。",
    ),
    "Piru Pro with every skin, scene, and app icon": (
        "Piru Pro，加上所有皮肤、场景和 App 图标",
        "Piru Pro，加上所有皮膚、場景和 App 圖示",
    ),
    "Piru fits its effect curves and Sleep Horizon to your check-ins. It also reads your sleep and heart rate from Apple Health.": (
        "Piru 会按你的签到校准效应曲线和预计入睡时间。它还会读取 Apple 健康里的睡眠和心率。",
        "Piru 會按你的簽到校準效應曲線和預計入睡時間。它還會讀取 Apple 健康裡的睡眠和心率。",
    ),
    "Public links": (
        "公开链接",
        "公開連結",
    ),
    "Share a live session through an encrypted link.": (
        "通过加密链接分享一场进行中的场次。",
        "透過加密連結分享一場進行中的場次。",
    ),
    "Share a session as a live web page. The page is end-to-end encrypted. Opening a link is always free.": (
        "把场次分享成实时网页。网页经过端到端加密。打开链接一直免费。",
        "把場次分享成即時網頁。網頁經過端對端加密。開啟連結一直免費。",
    ),
    "Skins, scenes, and app icons are sold apart from Piru Pro. Everything, Forever has all of them.": (
        "皮肤、场景和 App 图标不包含在 Piru Pro 里，需要单独购买。“全部内容，永久拥有”全部包含。",
        "皮膚、場景和 App 圖示不包含在 Piru Pro 裡，需要單獨購買。「全部內容，永久擁有」全部包含。",
    ),
    "Subscribe for %@ a month": (
        "订阅，每月 %@",
        "訂閱，每月 %@",
    ),
    "Subscribe for %@ a year": (
        "订阅，每年 %@",
        "訂閱，每年 %@",
    ),
    "Thank you for being here early. Everything that was free before is still free. The Founder icon stays yours.": (
        "感谢你早早来到这里。之前免费的一切仍然免费。创始版图标仍归你所有。",
        "感謝你早早來到這裡。之前免費的一切仍然免費。創始版圖示仍歸你所有。",
    ),
    "The 8 colors come with Everything, Forever.": (
        "这 8 种颜色包含在“全部内容，永久拥有”里。",
        "這 8 種顏色包含在「全部內容，永久擁有」裡。",
    ),
    "The Founder app icon is yours to keep on iPhone and iPad.": (
        "创始版 App 图标在 iPhone 和 iPad 上永久归你。",
        "創始版 App 圖示在 iPhone 和 iPad 上永久歸你。",
    ),
    "The prices didn’t load.": (
        "价格没有加载出来。",
        "價格沒有載入。",
    ),
    "Try 14 days free": (
        "免费试用 14 天",
        "免費試用 14 天",
    ),
    "What Changed? and Next Appointment": (
        "“有什么变化？”和“下次就诊”",
        "「有什麼變化？」和「下次就診」",
    ),
    "What Piru Pro adds": (
        "Piru Pro 增加的内容",
        "Piru Pro 增加的內容",
    ),
    "You don’t sign up. Nothing is charged.": (
        "无需注册。不收任何费用。",
        "無需註冊。不收任何費用。",
    ),
    "You own Everything, Forever.": (
        "你拥有“全部内容，永久拥有”。",
        "你擁有「全部內容，永久擁有」。",
    ),
    "Your 30 free days of Piru Pro have ended.": (
        "你的 30 天免费 Piru Pro 已结束。",
        "你的 30 天免費 Piru Pro 已結束。",
    ),
    "Your App Store subscription is active.": (
        "你的 App Store 订阅正在生效。",
        "你的 App Store 訂閱正在生效。",
    ),
    "Your Family Sharing group gets it too.": (
        "你的家人共享群组也能使用。",
        "你的家人共享群組也能使用。",
    ),
    "Your first compared week is free. Piru Pro compares every week after it.": (
        "你的第一次周对比免费。Piru Pro 会对比之后的每一周。",
        "你的第一次週對比免費。Piru Pro 會對比之後的每一週。",
    ),
    "Your free Piru Pro has ended": (
        "你的免费 Piru Pro 已结束",
        "你的免費 Piru Pro 已結束",
    ),
    "Yours to keep. Find it in Settings ▸ App Icon.": (
        "永久归你。在“设置”▸“App 图标”里找到它。",
        "永久歸你。在「設定」▸「App 圖示」裡找到它。",
    ),
    "%@ a year": (
        "每年 %@",
        "每年 %@",
    ),
    "%@ a month": (
        "每月 %@",
        "每月 %@",
    ),
    "Piru Pro is included in this copy of Piru.": (
        "此版本的 Piru 已包含 Piru Pro。",
        "此版本的 Piru 已包含 Piru Pro。",
    ),
    "Piru Pro is active.": ("Piru Pro 已激活。", "Piru Pro 已啟用。"),
    "Manage Subscription": ("管理订阅", "管理訂閱"),
    "Annual": ("按年", "按年"),
    "Continue free": ("继续免费使用", "繼續免費使用"),
    "Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period.": (
        "订阅将自动续费，除非在当前周期结束前至少 24 小时取消。",
        "訂閱將自動續訂，除非在目前週期結束前至少 24 小時取消。",
    ),
    "Your purchase unlocks as soon as it is approved.": (
        "购买获批后将立即解锁。",
        "購買獲批後將立即解鎖。",
    ),
    "^[%lld day](inflect: true) of Pro left": ("Pro 还剩 %lld 天", "Pro 還剩 %lld 天"),
    "14-day free trial": ("14 天免费试用", "14 天免費試用"),
    "Upgrade": ("升级", "升級"),
    "Everything you used in Piru stays free.": (
        "你此前在 Piru 中使用的一切继续免费。",
        "你此前在 Piru 中使用的一切繼續免費。",
    ),
    "Choose Founder Icon": ("选择创始版图标", "選擇創始版圖示"),
    "Sample preview": ("示例预览", "範例預覽"),
    "See 7-day rolling Mood, Focus, and Body carryover calibrated to your check-ins and Apple Health sleep and heart rate.": (
        "查看结合你的状态打卡以及 Apple 健康睡眠和心率校准的 7 天滚动情绪、专注度与身体延续曲线。",
        "查看結合你的狀態打卡以及 Apple 健康睡眠與心率校準的 7 天滾動情緒、專注度與身體延續曲線。",
    ),
    "Unlock with Piru Pro": ("通过 Piru Pro 解锁", "透過 Piru Pro 解鎖"),
    "Single-session curves, multi-day tolerance, and Sleep Horizon remain free.": (
        "单场次曲线、多日耐受度与预计入睡时间依然免费。",
        "單場次曲線、多日耐受度與預計入睡時間依然免費。",
    ),
    "Personalize with your sleep & heart rate": (
        "结合你的睡眠与心率个性化校准",
        "結合你的睡眠與心率個人化校準",
    ),
    "Create Public Link": ("创建公开链接", "建立公開連結"),
}

# Widget translations
WT = {
    # Today's Meds interactive widget.
    "Today's Meds": ("今日用药", "今日用藥"),
    "No meds today": ("今日无用药", "今日無用藥"),
    "All taken": (
        "全部已服用",
        "全部已服用",
    ),
    "That's everything today.": ("今天的都完成了。", "今天的都完成了。"),
    "Due · %@": ("待服用 · %@", "待服用 · %@"),
    "Take %@": ("服用 %@", "服用 %@"),
    "Take all supplements": ("服用全部补剂", "服用全部補充劑"),
    "Take Med": ("服用用药", "服用用藥"),
    "Take Supplements": ("服用补剂", "服用補充劑"),
    "Logs one dose of a scheduled med.": ("记录一次计划内用药。", "記錄一次排程用藥。"),
    "Logs your remaining supplements for today.": (
        "记录你今天剩余的补剂。",
        "記錄你今天剩餘的補充劑。",
    ),
    "Next Dose": ("下一剂", "下一劑"),
    "Countdown to your next scheduled med.": (
        "距离下一次计划用药的倒计时。",
        "距離下一次排程用藥的倒數計時。",
    ),
    "Today": (
        "今天",
        "今天",
    ),
    "%lld dose%@": ("%1$lld 个剂量", "%1$lld 個劑量"),
    "+%lld more": (
        "还有 %lld 项",
        "還有 %lld 項",
    ),
    "%lldm": ("%lld 分钟", "%lld 分鐘"),
    "%lldh %lldm": ("%1$lld 小时 %2$lld 分钟", "%1$lld 小時 %2$lld 分鐘"),
    "%@ %@": ("%@ %@", "%@ %@"),
    "%lld": ("%lld", "%lld"),
    # Hide Details
    "Nothing active": ("没有进行中的项目", "沒有進行中的項目"),
    "%lld active": ("%lld 项进行中", "%lld 項進行中"),
    "Since %@": ("自 %@ 起", "自 %@ 起"),
    "Last entry": ("上一条记录", "上一筆紀錄"),
    "Next reminder": ("下一个提醒", "下一個提醒"),
    "%lld of %lld today": ("今天 %1$lld / %2$lld", "今天 %1$lld / %2$lld"),
    "%lld items": ("%lld 项", "%lld 項"),
    "Open Piru once to see them here": (
        "打开一次 Piru，就能在这里看到",
        "開啟一次 Piru，就能在這裡看到",
    ),
    "Piru, dressed as you left them.": (
        "Piru，还穿着你上次搭好的装扮。",
        "Piru，還穿著你上次搭好的裝扮。",
    ),
    # ws2: public web links, AI & Agents, Shortcuts read actions, menu bar, Live Timeline
    "Live Timeline": ("实时时间轴", "即時時間軸"),
    "See where you are on your current session's curves.": (
        "查看你在当前场次曲线上的位置。",
        "查看你在目前場次曲線上的位置。",
    ),
}

# Watch app strings. The watch has its own catalog; shared words ("Log",
# "Amount", "Favorite", …) are drawn from `T` so the two never disagree.
WATCH_T = {
    "%@ %@": ("%@ %@", "%@ %@"),
    "alcohol.strength": ("酒精度", "酒精度"),
    **{
        key: T[key]
        for key in (
            "Amount",
            "Volume",
            "Log",
            "Quick Log",
            "Drink",
            "Favorite",
            "Favorite a substance or record an entry on your iPhone to find it here.",
            "^[%lld entry](inflect: true) syncing",
            # Drink presets and dosing labels from the shared ByVolumeDosing.
            "Beer",
            "Wine",
            "Shot",
            "Pint",
            "Espresso",
            "Filter Coffee",
            "Latte",
            "Cold Brew",
            "Black Tea",
            "Green Tea",
            "Matcha",
            "Tablet",
            "By Mass",
            "By Volume",
            "Concentration",
            "Strength",
            "%@ mL",
            # My Meds, in the phone card's words.
            "My Meds",
            "%lld of %lld taken",
            "Supplements",
            "Take All",
            "Taken",
            "Skipped",
            "Skipped for today",
            "Not taken yet",
            "Collapses the list",
            "Expands the list",
            "Records this entry",
            "Removes this entry",
        )
    },
    "No meds today": WT["No meds today"],
    "No Favorites Yet": ("还没有收藏", "還沒有收藏"),
    "No Drink Presets": ("没有饮品预设", "沒有飲品預設"),
    "Logged": ("已记录", "已記錄"),
    "Syncing to iPhone": ("正在同步到 iPhone", "正在同步到 iPhone"),
    "Decrease ABV": ("降低酒精度", "降低酒精度"),
    "Increase ABV": ("提高酒精度", "提高酒精度"),
    "Decrease concentration": ("降低浓度", "降低濃度"),
    "Increase concentration": ("提高浓度", "提高濃度"),
    "%@%% ABV": ("%@%% 酒精度", "%@%% 酒精度"),
    "%@ %@/mL": ("%1$@ %2$@/mL", "%1$@ %2$@/mL"),
    "≈ %@ %@": ("≈ %1$@ %2$@", "≈ %1$@ %2$@"),
    "≈ %@ g · ≈ %@ drinks": ("≈ %1$@ g · ≈ %2$@ 标准杯", "≈ %1$@ g · ≈ %2$@ 標準杯"),
    "%@ mL · %@%%": ("%1$@ 毫升 · %2$@%%", "%1$@ 毫升 · %2$@%%"),
    # Batch 1A + Batch 3A/3B
    "≈ %@ g · ≈ %@ units": ("≈ %1$@ g · ≈ %2$@ 酒精单位", "≈ %1$@ g · ≈ %2$@ 酒精單位"),
    "Energy Drink": ("能量饮料", "能量飲料"),
    "Large Energy Drink": ("大罐能量饮料", "大罐能量飲料"),
    "Cola": ("可乐", "可樂"),
}


def serialize_catalog(data: dict) -> str:
    """Serialize a String Catalog byte-for-byte the way Xcode does, so a no-op
    run produces an empty `git diff`.

    Three details matter and none are json.dumps defaults:
    - `separators=(",", " : ")` — Xcode puts spaces around the key colon.
    - empty entries (extracted-but-untranslated, English-only keys) are written
      `"key" : {\\n\\n    }`, not the collapsed `{}` json emits.
    - NO trailing newline — Xcode ends the file on the closing brace.
    Get any of these wrong and the whole file reformats.
    """
    text = json.dumps(
        data,
        indent=2,
        ensure_ascii=False,
        sort_keys=False,
        separators=(",", " : "),
    )
    return text.replace('" : {}', '" : {\n\n    }')


def plural_variations(forms: tuple[str, str, str]) -> dict:
    """A Russian-style counted string as a String Catalog `plural` variation.

    `forms` are the CLDR `one`, `few` and `many` texts ("%lld доза", "%lld дозы",
    "%lld доз"). A fraction reads like `few` ("1,5 дозы"), so `other` repeats it.
    Categories are written in the alphabetical order Xcode stores them in.
    """
    one, few, many = forms
    values = {"few": few, "many": many, "one": one, "other": few}
    return {
        category: {"stringUnit": {"state": "translated", "value": value}}
        for category, value in values.items()
    }


def apply_translations(
    catalog_path: Path,
    translations: dict,
    insert_keys: set | None = None,
    extra_languages: dict[str, dict[str, str | tuple[str, str, str]]] | None = None,
):
    """Fill zh-Hans/zh-Hant for every catalog key present in `translations`,
    then every language in `extra_languages` ({"es": {English: Spanish}}) for
    every catalog key that language covers.

    A language value that is a tuple of CLDR plural forms (see
    `plural_variations`) becomes that key's plural variation instead of a single
    string: the form for a counted key in a language Foundation's inflection
    engine does not agree, such as Russian.

    By default this only updates keys Xcode has already extracted and never
    adds new ones, so a catalog stays scoped to the strings its target
    references (the widget must not inherit every app string).

    `insert_keys` is an explicit allow-list of brand-new keys to insert when
    absent: strings added from the CLI that Xcode hasn't extracted yet.
    Keep it to the handful you actually added. They are appended;
    `reorder_catalogs` moves them to where Xcode keeps them.
    """
    insert_keys = insert_keys or set()
    original = catalog_path.read_text(encoding="utf-8")
    data = json.loads(original)
    strings = data.setdefault("strings", {})

    translated_count = 0
    added = []
    for key, (zh_hans, zh_hant) in translations.items():
        entry = strings.get(key)
        if entry is None:
            if key not in insert_keys:
                continue
            entry = {}
            strings[key] = entry
            added.append(key)
        locs = entry.setdefault("localizations", {})
        locs["zh-Hans"] = {"stringUnit": {"state": "translated", "value": zh_hans}}
        locs["zh-Hant"] = {"stringUnit": {"state": "translated", "value": zh_hant}}
        translated_count += 1

    # Languages authored as a flat English -> text dict. Update-only, like the
    # Chinese pass: a key the catalog lacks is skipped unless it is in
    # `insert_keys` (and then the Chinese loop above has already inserted it).
    for lang, table in (extra_languages or {}).items():
        for key, entry in strings.items():
            value = table.get(key)
            if not value:  # absent, or an empty string still awaiting its translation
                continue
            locs = entry.setdefault("localizations", {})
            if isinstance(value, tuple):
                locs[lang] = {"variations": {"plural": plural_variations(value)}}
            else:
                locs[lang] = {"stringUnit": {"state": "translated", "value": value}}
            # Xcode keeps a key's languages sorted.
            entry["localizations"] = dict(sorted(locs.items()))

    # English-only keys still lacking a translation in T (informational).
    missing = [
        key
        for key, entry in strings.items()
        if key.strip() and "localizations" not in entry and key not in translations
    ]

    # Written only when it changed, so a run that fills nothing leaves the file's date alone.
    filled = serialize_catalog(data)
    if filled != original:
        catalog_path.write_text(filled, encoding="utf-8", newline="\n")
    return translated_count, added, missing


CANONICAL_LANGUAGES = ("zh-Hans", "zh-Hant", "es", "es-ES", "ko", "ja", "fr", "pt-BR", "ru", "tr")


def write_catalog_if_changed(path: Path, catalog: dict) -> None:
    """Write `catalog` only when its content differs, so the key order on disk stands."""
    if path.exists() and json.loads(path.read_text(encoding="utf-8")) == catalog:
        return
    path.write_text(serialize_catalog(catalog), encoding="utf-8", newline="\n")


def extract_with_xcode(project_path: Path, languages=CANONICAL_LANGUAGES) -> bool:
    """Let Xcode add the strings its build extracts to every catalog.

    An `xcodebuild -exportLocalizations` → `-importLocalizations` round trip
    builds every target, adds each key the build finds that a catalog lacks,
    updates stale marks and comments, and writes every project `.xcstrings` in
    the order the IDE itself writes. It drops no key and takes about eleven
    minutes. A key it adds arrives untranslated, so the caller fills the
    catalogs again afterwards.

    Returns True on success, False if xcodebuild isn't available or fails (in
    which case the catalogs are left as the fill wrote them).
    """
    if not project_path.exists():
        print(f"  (skipped the Xcode round trip: {project_path} not found)")
        return False

    # A contributor on Linux, or on a Mac without Xcode, still gets the filled
    # catalogs; only the round trip itself needs xcodebuild.
    if shutil.which("xcodebuild") is None:
        print("  (skipped the Xcode round trip: no xcodebuild)")
        return False

    # Both steps compile the project to read its strings. With DERIVED_DATA set, they reuse that
    # folder's modules and packages; without it xcodebuild starts a cold folder keyed to the
    # checkout's path, and each import rebuilds it.
    # xcodebuild takes -derivedDataPath only beside a scheme.
    # The export's build never writes the Processed-Info.plist that a tool target embedding its
    # Info.plist (piru-mcp) links, so the section is left out of a build that ships nothing.
    shared: list[str] = ["CREATE_INFOPLIST_SECTION_IN_BINARY=NO"]
    if derived := os.environ.get("DERIVED_DATA"):
        shared += ["-scheme", "Piru", "-derivedDataPath", derived]
        packages = Path(derived).parent / "SourcePackages"
        if packages.is_dir():
            shared += ["-clonedSourcePackagesDirPath", str(packages)]

    # The import rewrites the project in its own form, which drops piru-mcp's exclusions of its
    # Info.plist and entitlements; only the catalogs are the round trip's to change.
    project_files = {path: path.read_bytes() for path in project_path.glob("*.xcproj")}
    try:
        return _round_trip(project_path, languages, shared)
    finally:
        for path, content in project_files.items():
            if path.read_bytes() != content:
                path.write_bytes(content)


def _round_trip(project_path: Path, languages, shared: list[str]) -> bool:
    """The export and import steps of ``extract_with_xcode``."""
    with tempfile.TemporaryDirectory(prefix="piru-loc-") as tmp:
        tmp_path = Path(tmp)
        export = [
            "xcodebuild",
            "-exportLocalizations",
            "-project",
            str(project_path),
            "-localizationPath",
            str(tmp_path),
            *shared,
        ]
        for lang in languages:
            export += ["-exportLanguage", lang]

        try:
            result = subprocess.run(export, capture_output=True, text=True)
        except FileNotFoundError:
            print("  (xcodebuild unavailable — catalogs left as filled)")
            return False
        if result.returncode != 0:
            print("  (the Xcode export failed — catalogs left as filled)")
            # The build's own errors are on stdout; stderr holds only xcodebuild's summary.
            errors = [line for line in result.stdout.splitlines() if line.startswith("error:")]
            print("\n".join(dict.fromkeys(errors)) or result.stderr.strip()[-500:])
            return False

        for lang in languages:
            xcloc = tmp_path / f"{lang}.xcloc"
            if not xcloc.exists():
                print(f"  (the Xcode export produced no {xcloc.name} — skipping)")
                continue
            imp = subprocess.run(
                [
                    "xcodebuild",
                    "-importLocalizations",
                    "-project",
                    str(project_path),
                    "-localizationPath",
                    str(xcloc),
                    *shared,
                ],
                capture_output=True,
                text=True,
            )
            if imp.returncode != 0:
                print(f"  (the Xcode import of {lang} failed)")
                print(imp.stderr.strip()[-500:])
                return False

    return True


def sync_writes_xcode_order() -> bool:
    """Whether `xcstringstool sync` here writes keys in the order Xcode's editor does.

    It does from Xcode 27.3 on macOS 27.3. Before either, sync has an order of
    its own, and a catalog it wrote is reordered by the IDE's next build.
    """
    try:
        version = subprocess.run(
            ["xcrun", "xcodebuild", "-version"], capture_output=True, text=True
        ).stdout
    except FileNotFoundError:
        return False
    xcode = re.search(r"Xcode (\d+)\.(\d+)", version)
    macos = re.match(r"(\d+)\.(\d+)", platform.mac_ver()[0])
    if not xcode or not macos:
        return False
    return (int(xcode[1]), int(xcode[2])) >= (27, 3) and (int(macos[1]), int(macos[2])) >= (27, 3)


#: A key no target uses. `xcstringstool sync` rewrites a catalog only when it has a string
#: to add, so `reorder_catalogs` hands it this one and takes it out again.
_PLACEHOLDER_KEY = "translate_catalog.py reorder placeholder"


def reorder_catalogs(catalogs: list[Path]) -> bool:
    """Rewrite each catalog with its keys in the order Xcode's editor writes them.

    `apply_translations` appends new `insert_keys` at the end of a catalog, and
    Xcode keeps keys in a collation order Python can't reproduce. Whenever
    `xcstringstool sync` writes a catalog it writes every key in that order, so
    each catalog is synced against one placeholder key, which is then removed.
    The work happens on a copy and a catalog already in order is left untouched.

    Call only where `sync_writes_xcode_order()` holds. Returns False, with the
    catalogs as they were, if sync fails.
    """
    with tempfile.TemporaryDirectory(prefix="piru-loc-") as tmp:
        for index, catalog in enumerate(catalogs):
            folder = Path(tmp) / str(index)
            folder.mkdir()
            # sync names the table after the file, so the copy keeps the catalog's name.
            copy = folder / catalog.name
            original = catalog.read_text(encoding="utf-8")
            copy.write_text(original, encoding="utf-8")
            placeholder = folder / "placeholder.stringsdata"
            placeholder.write_text(
                json.dumps(
                    {
                        "source": "/dev/null",
                        "tables": {catalog.stem: [{"comment": "", "key": _PLACEHOLDER_KEY}]},
                        "version": 1,
                    }
                ),
                encoding="utf-8",
            )
            # Without the flag, sync marks stale every key the placeholder file lacks.
            result = subprocess.run(
                [
                    "xcrun",
                    "xcstringstool",
                    "sync",
                    str(copy),
                    "--stringsdata",
                    str(placeholder),
                    "--skip-marking-strings-stale",
                ],
                capture_output=True,
                text=True,
            )
            data = json.loads(copy.read_text(encoding="utf-8"))
            if result.returncode != 0 or data["strings"].pop(_PLACEHOLDER_KEY, None) is None:
                print(f"  (xcstringstool sync failed on {catalog} — left in the script's order)")
                print(result.stderr.strip()[-500:])
                return False
            ordered = serialize_catalog(data)
            if ordered != original:
                catalog.write_text(ordered, encoding="utf-8")
    return True


sys.path.insert(0, str(Path(__file__).resolve().parent / "localization"))
from ja_moa_translations import JA_MOA  # noqa: E402
from ja_overview_translations import JA_OVERVIEW  # noqa: E402
from ja_reference_translations import JA_REFERENCE  # noqa: E402
from ja_safety_translations import JA_SAFETY  # noqa: E402
from ja_translations import JA  # noqa: E402

try:
    from ko_moa_translations import KO_MOA
except ImportError:
    KO_MOA: dict[str, str] = {}

try:
    from moa_translations import MOA_DESCRIPTIONS, MOA_SUMMARIES

    T.update(MOA_SUMMARIES)
    T.update(MOA_DESCRIPTIONS)
except ImportError:
    pass

try:
    from es_translations import ES, ES_ES
except ImportError:
    ES: dict[str, str] = {}
    ES_ES: dict[str, str] = {}

try:
    from ko_translations import KO
except ImportError:
    KO: dict[str, str] = {}

try:
    from fr_translations import FR
except ImportError:
    FR: dict[str, str] = {}

try:
    from pt_br_translations import PT_BR
except ImportError:
    PT_BR: dict[str, str] = {}

try:
    from ru_translations import RU, RU_PLURALS
except ImportError:
    RU: dict[str, str] = {}
    RU_PLURALS: dict[str, tuple[str, str, str]] = {}

try:
    from tr_translations import TR
except ImportError:
    TR: dict[str, str] = {}

# `es` is neutral Spanish for every region. `es-ES` is authored as only the few
# strings Spain must see differently (the iOS Settings app is "Ajustes" there),
# but written out in full: iOS does NOT fall back per key from es-ES to es — a
# key missing from the es-ES table shows in English on a Spain iPhone. `ko` and `fr`
# are Korean and French for every region; the app ships no regional variant of either.
# `pt-BR` is Brazilian Portuguese, the only Portuguese the app ships. `ru` is
# Russian for every region; the app ships no regional variant of it. Its counted
# phrases are plural variations (`RU_PLURALS`): Foundation does not inflect Russian.
# `tr` is Turkish; a noun after a number stays singular, so its counted phrases
# are written plainly, without inflection markup.
EXTRA_LANGUAGES = {
    "es": ES,
    "es-ES": {**ES, **ES_ES},
    "ko": KO,
    "ja": JA,
    "fr": FR,
    "pt-BR": PT_BR,
    "ru": {**RU, **RU_PLURALS},
    "tr": TR,
}

#: The app's catalog.
APP_CATALOG = "Piru/Localizable.xcstrings"

#: Each target's catalog, and the list in `fill` that inserts a new key into it.
INSERT_LISTS = {
    APP_CATALOG: "NEW_KEYS",
    "PiruWidget/Localizable.xcstrings": "WIDGET_NEW_KEYS",
    "PiruLiveActivityExtension/Localizable.xcstrings": "ACTIVITY_NEW_KEYS",
    "PiruWatch Watch App/Localizable.xcstrings": "WATCH_T",
}

#: Keyed by text the database supplies at runtime, so no Swift literal names its keys.
MECHANISM_CATALOG = "Piru/MechanismOfAction.xcstrings"

#: Catalogs of database prose in Japanese only, each keyed by the complete English text.
JA_PROSE_CATALOGS = {
    "Piru/SubstanceOverview.xcstrings": JA_OVERVIEW,
    "Piru/SubstanceSafety.xcstrings": JA_SAFETY,
    "Piru/SubstanceReference.xcstrings": JA_REFERENCE,
}

#: Stands for one argument: `\(count)` in a Swift literal, `%lld` or `${count}` in a key.
_ARGUMENT = "\x00"
_FORMAT_SPECIFIER = re.compile(
    r"%%|\$\{[^}]*\}"
    r"|%(?:\d+\$)?[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|j|t)?[@dDiuUxXoOfeEgGcCsSpaAF]"
)
_SWIFT_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}

# What marks a literal as one Swift looks up in a catalog: a call that takes a localized
# string (also through `condition ? "a" : "b"`), a localized type named on its line, or a
# scope declared to return one.
_LOCALIZING_CALL = re.compile(
    r"(?:\b(?:Text|Label|Button|Toggle|Section|Picker|Link|Menu|LabeledContent|NavigationLink"
    r"|TextField|SecureField|Gauge|ProgressView|ContentUnavailableView|LocalizedStringKey"
    r"|LocalizedStringResource|NSLocalizedString|IntentDescription)\("
    r"|\.(?:navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue"
    r"|configurationDisplayName|description|help)\("
    r"|@Parameter\(title:|\bDisplayRepresentation\(title:|\bTypeDisplayRepresentation\(name:"
    r"|\blocalized:)\s*"
    r"(?:[^()\"\n]*\?\s*(?:\"(?:[^\"\\\n]|\\.)*\"\s*:\s*)?)?$"
)
_LOCALIZED_TYPE = re.compile(r"\bLocalizedString(?:Resource|Key)\b")
_LOCALIZED_SCOPE = re.compile(r"(?:->|:)\s*\[?\s*LocalizedString(?:Resource|Key)\b[\]?!\s]*$")
_DECLARATION = re.compile(r"\b(?:func|var|let|init|subscript)\b|->")
_CASE_PATTERN = re.compile(r"^\s*case\b[^:]*$")


def key_shape(text: str) -> str:
    """A catalog key, or a Swift literal, with each argument replaced by one marker.

    `Text("\\(taken) of \\(due) doses")` is the key `%lld of %lld doses`; both have the
    shape `<argument> of <argument> doses`.
    """
    return _FORMAT_SPECIFIER.sub(lambda match: "%" if match[0] == "%%" else _ARGUMENT, text)


def swift_string_literals(source: str) -> list[tuple[str, int, bool]]:
    """Every string literal in Swift source, as (text, offset, localizing).

    `text` has escapes resolved and each interpolation replaced by the argument marker;
    a literal inside an interpolation is listed too. `offset` is where the literal
    opens. `localizing` says Swift looks the literal up in a catalog wherever it
    appears. A literal that reaches a localized parameter of the project's own
    (`Row(title: "Dose")`) carries no such mark, so `localizing` is False for it.
    """
    found: list[tuple[str, int, bool]] = []
    scopes: list[bool] = []
    length = len(source)

    def skip_interpolation(i: int) -> int:
        depth = 1
        while i < length and depth:
            character = source[i]
            if character == '"':
                i = read_literal(i)
                continue
            depth += (character == "(") - (character == ")")
            i += 1
        return i

    def read_literal(i: int) -> int:
        start = i
        multiline = source.startswith('"""', i)
        quote = '"""' if multiline else '"'
        i += len(quote)
        parts: list[str] = []
        while True:
            if i >= length:
                return i
            character = source[i]
            if character == "\\" and i + 1 < length:
                escaped = source[i + 1]
                if escaped == "(":
                    i = skip_interpolation(i + 2)
                    parts.append(_ARGUMENT)
                elif escaped == "u" and (
                    scalar := re.match(r"\{([0-9A-Fa-f]{1,8})\}", source[i + 2 :])
                ):
                    parts.append(chr(int(scalar[1], 16)))
                    i += 2 + scalar.end()
                elif escaped == "\n" and multiline:
                    i += 2
                    while i < length and source[i] in " \t":
                        i += 1
                else:
                    parts.append(_SWIFT_ESCAPES.get(escaped, escaped))
                    i += 2
                continue
            if source.startswith(quote, i):
                i += len(quote)
                break
            if character == "\n" and not multiline:
                return i
            parts.append(character)
            i += 1
        text = "".join(parts)
        if multiline:
            lines = text.split("\n")
            text = "\n".join(line.removeprefix(lines[-1]) for line in lines[1:-1])
        line = source[source.rfind("\n", 0, start) + 1 : start]
        localizing = (
            bool(_LOCALIZING_CALL.search(source[max(0, start - 200) : start]))
            or bool(_LOCALIZED_TYPE.search(line))
            or (bool(scopes) and scopes[-1] and not _CASE_PATTERN.match(line))
        )
        found.append((text, start, localizing))
        return i

    i = 0
    while i < length:
        character = source[i]
        if source.startswith("//", i):
            end = source.find("\n", i)
            i = length if end == -1 else end
        elif source.startswith("/*", i):
            end = source.find("*/", i + 2)
            i = length if end == -1 else end + 2
        elif source.startswith('#"', i):
            end = source.find('"#', i + 2)
            if end != -1:
                found.append((source[i + 2 : end], i, False))
            i = i + 2 if end == -1 else end + 2
        elif character == '"':
            i = read_literal(i)
        elif character == "{":
            header = source[source.rfind("\n", 0, i) + 1 : i]
            inherited = bool(scopes) and scopes[-1] and not _DECLARATION.search(header)
            scopes.append(bool(_LOCALIZED_SCOPE.search(header)) or inherited)
            i += 1
        elif character == "}":
            if scopes:
                scopes.pop()
            i += 1
        else:
            i += 1
    return found


def catalog_sources(root: Path) -> dict[str, list[Path]]:
    """The Swift each target's `Localizable.xcstrings` takes its strings from.

    Read from the project's folder membership: every folder the target compiles whole,
    plus the files of another folder it takes one by one (the watch app's handful
    from `Shared/`).
    """
    text = (root / "Piru.xcodeproj/project.xcproj").read_text(encoding="utf-8")
    # The project file is JSON with a comma after the last item of each list and object.
    project = json.loads(re.sub(r",(?=\s*[\]}])", "", text))
    folders = [entry for entry in project["files"] if entry.get("kind") == "folder"]
    sources: dict[str, list[Path]] = {}
    for folder in folders:
        catalog = f"{folder['path']}/Localizable.xcstrings"
        if not (root / catalog).exists():
            continue
        target = folder["target-membership"][0]
        swift: list[Path] = []
        for other in folders:
            if target in other.get("target-membership", []):
                swift.append(root / other["path"])
            for exception in other.get("membership-exceptions", []):
                if exception["target"] == target:
                    swift += [
                        root / other["path"] / name for name in exception.get("inclusions", [])
                    ]
        sources[catalog] = swift
    return sources


def forgotten_keys(root: Path) -> list[tuple[str, str, str]]:
    """Translated strings the code shows that their catalog has no entry for.

    `apply_translations` fills only keys a catalog already holds, so a string that has
    translations in the tables and no catalog entry is shown in English, with nothing
    to say so. Each one is returned as (catalog, key, "file:line" of the literal).

    In the app's catalog every literal counts: that catalog holds nearly every key the
    tables translate, so a translated key it lacks that is written in the app's Swift is
    a new string. The widget, Live Activity and watch catalogs hold only what their
    target localizes, and their Swift is full of literals the app translates and they
    never show (sample substances, engine labels), so there a literal counts only where
    `swift_string_literals` marks it as localizing.

    A key with fewer than three letters is skipped: `%@ %@` has the shape of any
    literal made of two interpolations.
    """
    translated = set(T) | set(WT) | set(WATCH_T)
    for table in EXTRA_LANGUAGES.values():
        translated |= set(table)

    forgotten: list[tuple[str, str, str]] = []
    literals: dict[Path, list[tuple[str, int, bool]]] = {}
    for catalog, sources in sorted(catalog_sources(root).items()):
        strings = json.loads((root / catalog).read_text(encoding="utf-8"))["strings"]
        held = {key_shape(key) for key in strings}
        candidates = {
            key_shape(key): key
            for key in sorted(translated)
            if key not in strings
            and key_shape(key) not in held
            and sum(character.isalpha() for character in key_shape(key)) >= 3
        }
        if not candidates:
            continue
        reported: set[str] = set()
        files = [
            file
            for source in sources
            for file in (sorted(source.rglob("*.swift")) if source.is_dir() else [source])
        ]
        for file in sorted(files):
            if file not in literals:
                literals[file] = swift_string_literals(file.read_text(encoding="utf-8"))
            for text, offset, localizing in literals[file]:
                if catalog != APP_CATALOG and not localizing:
                    continue
                # A literal with a `%` beside an interpolation has two readings.
                for shape in (text, key_shape(text)):
                    key = candidates.get(shape)
                    if key is None or key in reported:
                        continue
                    reported.add(key)
                    line = file.read_text(encoding="utf-8").count("\n", 0, offset) + 1
                    forgotten.append((catalog, key, f"{file.relative_to(root)}:{line}"))
    return forgotten


def report_forgotten_keys(forgotten: list[tuple[str, str, str]]) -> None:
    """Print what `forgotten_keys` found, and what to do about each catalog's keys."""
    count = len(forgotten)
    print(
        f"✘ {count} translated string{'' if count == 1 else 's'} the code shows "
        f"{'has' if count == 1 else 'have'} no catalog entry and would show in English:"
    )
    for catalog in sorted({row[0] for row in forgotten}):
        print(f"  {catalog}")
        for _, key, where in sorted(row for row in forgotten if row[0] == catalog):
            print(f"    {key!r}  ({where})")
        print(
            f"    Add each key to {INSERT_LISTS[catalog]} in translate_catalog.py and run it again,"
            " or run it with --extract."
        )
    print(
        "  A literal the code never localizes is no forgotten string: delete its rows from the"
        " translation tables."
    )


def fill(project_root: Path) -> None:
    """Write every table's translations into the catalogs under `project_root`.

    A catalog comes out with its keys where they were; a key this inserts is appended.
    """
    # Brand-new strings added from the CLI that Xcode hasn't extracted into the
    # catalog yet. List them here so they get inserted; clear once Xcode has
    # picked them up on a real build (after which they're update-only).
    NEW_KEYS: set[str] = {
        # Import Into Piru and Export Piru Journal shortcuts
        "Import Into Piru",
        "Imports a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet into your journal.",
        "File",
        "A Piru backup, a PsychonautWiki Journal export, or a CSV or TSV spreadsheet",
        "Import ${file} into Piru",
        "Merge",
        "Replace",
        "Adds the file's entries to your journal",
        "Deletes your journal, then restores the file",
        "This deletes your current journal and restores only the file's entries. A copy of the journal is kept in Saved Copies first.",
        "Unlock Piru to import a file.",
        "This backup is sealed with a passphrase. Import it in Piru, under Devices & Backup, to enter it.",
        "This file holds other people's doses. Import it in Piru, under Devices & Backup, to choose whose journal each person's doses go into.",
        "This file changes how Piru shows library substances or its source priority. Import it in Piru, under Devices & Backup, to review the change first.",
        "This backup holds profiles that need a choice. Import it in Piru, under Devices & Backup, to choose where each goes.",
        "Only a Piru backup can replace your journal. Choose Merge to add this file's entries to it.",
        "Piru can't tell this sheet's columns, date order or decimal mark on its own. Import it in Piru, under Devices & Backup, to check them.",
        "Imported ^[%lld entry](inflect: true), %lld already in your journal.",
        "Imported ^[%lld entry](inflect: true).",
        "Skipped ^[%lld entry](inflect: true) Piru couldn't read.",
        "Export Piru Journal",
        "Exports your journal as a Piru backup, a PsychonautWiki Journal file or a CSV spreadsheet, unencrypted, for a shortcut to save or send.",
        "Export Piru journal as ${format}",
        "Unlock Piru to export your journal.",
        # Personalize sheet: a name that no longer resolves
        "“%@” isn’t in the library or your custom substances anymore.",
        "Uses a separate Piru passcode; your phone's screen lock does not unlock Piru.",
        "%@ isn't in Sharing yet. Accepting this session also adds them so you can share back.",
        "%@ is already in Sharing.",
        "Hide Details shows only times in notifications, omitting substance names and doses.",
        "Hide Details shows only times in notifications, omitting substance names and doses. On this version of Android, hiding Piru in recent apps also blocks screenshots while Lock Piru is on.",
        "“What Changed?” can then count from that day.",
        # 1.20 QA: the focus state, the ••• buttons, the Mac Settings… command
        "Open Piru to see your session here.",
        "Still no answer from the App Store.",
        "Piru Pro is included in this copy of Piru.",
        # Piru Pro in plain words: the sheet, the notices, the tiers
        "14 days free",
        "30 days of Piru Pro free",
        "4 Weeks and Since Appointment in What Changed?",
        "4 scenes behind Piru: Garden, Rainy Night, Stars, and Reading Room. They come with Everything, Forever.",
        "7-Day Effects in Insights",
        "7-Day Effects, longer comparisons, the appointment summary, fitted curves, and the whole wardrobe now need Piru Pro. Nothing you logged or wrote is gone.",
        "8 more colors for Piru on your Home Screen. They come with Everything, Forever.",
        "8 more colors for Piru on your Home Screen.",
        "A PDF with your questions, what changed, and your diary notes since the last visit. You choose what goes in.",
        "A one-page summary in Next Appointment",
        "Buy a skin once. It is yours to keep. Everything, Forever includes every skin.",
        "Buy for %@",
        "Check your connection. Then try again.",
        "Compare 4 weeks or everything since your last visit. Export a one-page summary.",
        "Compare 4 weeks with the 4 weeks before. Or compare everything since your last appointment.",
        "Compare longer stretches",
        "Curves fitted to you, 7-Day Effects, comparisons, and Everything, Forever",
        "Curves fitted to you, 7-Day Effects, longer comparisons, and an appointment summary.",
        "Effect curves and Sleep Horizon follow your check-ins and Apple Health.",
        "Every Piru Pro feature. You pay once.",
        "Every app icon",
        "Every piece in every color. Save outfits under a name.",
        "Every scene",
        "Every skin in the shop. New skins are included.",
        "Every skin",
        "Every wardrobe piece in every color",
        "Every wardrobe piece in every color. Save your outfits.",
        "Family Sharing",
        "Free for 14 days. Then %@ a year.",
        "Free for you for ^[%lld more day](inflect: true).",
        "Garden, Rainy Night, Stars, and Reading Room behind Piru.",
        "Hosted links need Piru Pro. Opening a link is always free. Your own relay is free too.",
        "Logging, curves, interactions, tolerance, Sleep Horizon, reminders, sync, and backups stay free.",
        "Mood, Focus, and Body across the whole week. Each day carries into the next.",
        "Mood, Focus, and Body across your last 7 days.",
        "Pay once",
        "Piru Pro for good",
        "Piru Pro is free for you for 30 days.",
        "Piru Pro is free for you for ^[%lld more day](inflect: true).",
        "Piru Pro is free for you until %@.",
        "Piru Pro shows more of your journal at once. It also fits your curves to you.",
        "Piru Pro with every skin, scene, and app icon",
        "Piru fits its effect curves and Sleep Horizon to your check-ins. It also reads your sleep and heart rate from Apple Health.",
        "Public links",
        "Share a live session through an encrypted link.",
        "Share a session as a live web page. The page is end-to-end encrypted. Opening a link is always free.",
        "Skins, scenes, and app icons are sold apart from Piru Pro. Everything, Forever has all of them.",
        "Subscribe for %@ a month",
        "Subscribe for %@ a year",
        "Thank you for being here early. Everything that was free before is still free. The Founder icon stays yours.",
        "The 8 colors come with Everything, Forever.",
        "The Founder app icon is yours to keep on iPhone and iPad.",
        "The prices didn’t load.",
        "Try 14 days free",
        "What Changed? and Next Appointment",
        "What Piru Pro adds",
        "You don’t sign up. Nothing is charged.",
        "You own Everything, Forever.",
        "Your 30 free days of Piru Pro have ended.",
        "Your App Store subscription is active.",
        "Your Family Sharing group gets it too.",
        "Your first compared week is free. Piru Pro compares every week after it.",
        "Your free Piru Pro has ended",
        "Yours to keep. Find it in Settings ▸ App Icon.",
        "%@ a year",
        "%@ a month",
        # The paywall's lead, the gift notices, the tray's logged line
        "%@: %@ logged %@",
        "%@: logged %@",
        "Curves fitted to you",
        "Your last 7 days as one curve",
        "Keep comparing your weeks",
        "One page for your appointment",
        "A link anyone can open",
        "A place for Piru",
        "Piru in another color",
        "Your first compared week is free. Piru Pro compares every week after it, 4 weeks at a time, and everything since your last appointment.",
        "Because you were here before Piru Pro, it is open to you until %@, with no sign-up and no billing.",
        "Curves fitted to your check-ins",
        "Thank you for being here early. Everything that was free before Piru Pro is still free, and the Founder icon stays yours.",
        "7-Day Effects, longer comparisons, the appointment summary, and fitted curves are part of Piru Pro again. Nothing you logged or wrote is gone.",
        "See Piru Pro",
        "Trying on %@. With Piru Pro, pages to go: %lld",
        "^[%lld day](inflect: true) of Pro left",
        "Sharp",
        "More Options",
        "Settings…",
        "%lld missed",
        "Pages to go: %lld",
        "%lld of %lld days",
        "%lld open",
        "%lld skipped",
        "%lld taken",
        "%lld taken · %lld skipped · %lld missed",
        "4 Weeks",
        "A few pages in the Diary, and your days show up here side by side.",
        "A page a day, and a wardrobe for Piru",
        "A picture of Piru",
        "A quiet timer, and company",
        "About the same",
        "Add a Past Appointment",
        "Add Appointment",
        "Answer",
        "Answers",
        "Answers before: %lld",
        "Answers now: %lld",
        "Anything to remember?",
        "App Icon",
        "Appetite",
        "Background",
        "Before",
        "Changes in Your Routine",
        "Club",
        "Club isn’t open yet. Until it is, everything in it is yours to use.",
        "Compare weeks, months, or everything since your last appointment, and take one page of it with you.",
        "Compare with the week before",
        "Compare your weeks",
        "Couldn’t Change the Icon",
        "Delete Appointment",
        "Diary",
        "Dress Piru",
        "Easy",
        "Empty",
        "Every piece on the Diary’s track, every color, and outfits you can save.",
        "Everything in the wardrobe is yours.",
        "Focus",
        "Focus with Piru",
        "Getting Started",
        "Good morning. How is it going?",
        "Hard",
        "Higher than before",
        "Honey",
        "How is the day going?",
        "How the days were, from 1 to 5",
        "How was today?",
        "I kept that day for you.",
        "I would like to ask",
        "Keep the questions that come up until then in one place.",
        "Last Appointment",
        "Logging, curves, interactions, reminders, sync, backups and every safety feature are free, and stay free. What you earn in the Diary is yours to keep, with or without Club.",
        "Lower than before",
        "Middle",
        "Middle %@, about the same",
        "Middle %@, answers: %lld",
        "Middle %@, higher than before",
        "Middle %@, lower than before",
        "Names of Meds",
        "Next Appointment",
        "No answers",
        "No goal",
        "Nothing written yet",
        "One Page to Bring",
        "Only Piru is in the picture. Nothing from your journal is.",
        "Original",
        "Outfit %lld",
        "Piru closed the book. Stretch a little.",
        "Places and icons",
        "Plain",
        "Poor",
        "Questions",
        "Questions, and one page to bring",
        "Rain, stars, a garden and a library behind Piru, and Piru on your Home Screen.",
        "Rainy Night",
        "Reading Room",
        "Renews until you cancel it in the App Store.",
        "Routine",
        "Save This Outfit",
        "Scattered",
        "Self-reported in Piru. Counts of my own answers, not a measurement and not medical advice.",
        "Share Piru",
        "Show Piru in the Journal",
        "Since Appointment",
        "Since my last appointment",
        "Snow",
        "Stars",
        "Steady",
        "Stop",
        "That was good company.",
        "That’s how it went",
        "The whole wardrobe",
        "These are your own answers, counted. A difference between two weeks doesn’t say what caused it.",
        "This Week",
        "Time’s up",
        "Today’s page is written.",
        "Too few days to compare",
        "Trying on %@.",
        "Trying on %@. Pages to go: %lld",
        "Wardrobe",
        "We can still write that day.",
        "Week",
        "Weekly Goal",
        "What are you working on? I’ll read.",
        "What changed",
        "What changed?",
        "What Changed?",
        "What do you want to ask?",
        "What You Wrote",
        "Who it’s with",
        "Window",
        "Write Today’s Page",
        "Written",
        "You’re in Club. Thank you for keeping Piru going.",
        "Your questions, what changed, and your answers since the last visit. You choose what is on it.",
        "Angel",
        "Angel Wings",
        "Autumn",
        "Backwards",
        "Bat Wings",
        "Beanie",
        "Bell Collar",
        "Beret",
        "Berry",
        "Black",
        "Blue",
        "Bow Tie",
        "Brown",
        "Bunny Ears",
        "Butterfly",
        "Cap",
        "Cape",
        "Cat Ears",
        "Cat Tail",
        "Classic",
        "Coral",
        "Crimson",
        "Crown",
        "Curved Brim",
        "Daisies",
        "Dapper",
        "Denim",
        "Devil Horns",
        "Devil Tail",
        "Face",
        "Fairy Wings",
        "Flat Brim",
        "Floating",
        "Flower Crown",
        "Frog Hat",
        "Garden",
        "Ginger",
        "Gold",
        "Graduation Cap",
        "Green",
        "Gray",
        "Halo",
        "Hats, ribbons, wings and tails for Piru",
        "Head",
        "Headphones",
        "Heart Balloon",
        "Heart Cheeks",
        "Heart Glasses",
        "Ice",
        "Kitty",
        "Leaf",
        "Lilac",
        "Little Devil",
        "Looks",
        "Match Piru",
        "Midnight",
        "Mint",
        "Monocle",
        "Music",
        "Music Notes",
        "Mustard",
        "Navy",
        "Neck",
        "Necktie",
        "Nightcap",
        "Nurse",
        "Nurse Cap",
        "Oat",
        "Party",
        "Party Hat",
        "Peach",
        "Pearls",
        "Piece",
        "Pink",
        "Piru’s Wardrobe",
        "Pixel Glasses",
        "Red",
        "Ribbon",
        "Rose Gold",
        "Roses",
        "Round Glasses",
        "Sage",
        "Sakura",
        "Santa Hat",
        "Scarf",
        "Scholar",
        "Silver",
        "Sky",
        "Sparkles",
        "Sprout",
        "Star Sticker",
        "Stethoscope",
        "Straw Hat",
        "Sunset",
        "Surprise Me",
        "Tail",
        "Take Everything Off",
        "Took off %@ to make room.",
        "Top Hat",
        "Violets",
        "White",
        "Wings",
        "Winter",
        "Witch",
        "Witch Hat",
        "%@ needs your invite to add you back.",
        "Only in Your Journal",
        "Sees nothing of your journal",
        "New Profile on This iPhone",
        "New Profile on This iPad",
        "New Profile on This Mac",
        "New Profile on This Phone",
        "Someone with Their Own Device",
        "Their Own Devices",
        "%@ is in Profiles already.",
        "%@ is in Profiles now. No device was added.",
        "%@ isn't in Profiles yet. Adding this adds them, so you can share back.",
        "library.common",
        "alcohol.strength",
        "Delete Med and %@",
        "Delete Product",
        "Delete this product?",
        "Doses you logged with it stay in your journal.",
        "How pleasant it is likely to feel. It settles back to the baseline as the effect wears off.",
        "Modeled dopamine (solid) and the level it adapts to (dashed). The gap above that level is what the model reads as reward.",
        "How full the modeled vesicle stores are. Releasers draw them down; synthesis refills them, slower while dopamine is still high. Low stores weigh on Energy as lethargy.",
        "Above the baseline reads as pleasant. Low dopamine stores do not pull Feeling down: they show on the stores chart and weigh on Energy.",
        "Dopamine adapts toward its recent level. The gap above that level is what the model reads as reward.",
        "Me",
        "This device's own profile can't be deleted.",
        "That profile no longer exists.",
        "A profile needs a name.",
        "Profiles",
        "Manage Profiles…",
        "Profile: %@",
        "Profile",
        "%@'s journal",
        "Each profile is its own journal. Deleting one deletes its journal.",
        "Add Profile",
        "This device · Apple Health",
        "New Profile",
        "Couldn't Save Profile",
        "Avatar",
        "Letters",
        "Emoji",
        "From the name",
        "One emoji",
        "Delete Profile",
        "Delete %@?",
        "Delete %@ and Their Journal",
        "%@'s journal goes with the profile: every dose, session, note and med logged for them.",
        "Couldn't Delete Profile",
        "Rose",
        "Plum",
        "Violet",
        "Indigo",
        "Ocean",
        "Teal",
        "Forest",
        "Amber",
        "Times since last dose",
        "How pleasant it is likely to feel. Below the baseline is a comedown.",
        "How activated or sedated. Below the baseline is sedation.",
        "Above the baseline reads as pleasant, below it as a comedown. An opioid adds warmth of its own but does not cancel a stimulant's comedown.",
        "Morning partly logged, evening not logged",
        "Morning not logged, evening partly logged",
        "Taken at %@",
        "Taken at",
        "When did you take %@?",
        "Hidden Classes",
        "Hide Supplements",
        "Keeps supplement entries, and doses logged from a Quiet med, out of the Journal.",
        "Hide Meds & Other Classes",
        "Keeps Peptides, Mind & Cognition, Pharmaceuticals, and Other / Miscellaneous entries out of the Journal.",
        "Hidden entries stay recorded, and Search, exports, and the rest of Insights still include them. Insights ▸ Usage never counts supplements or doses logged from a Quiet med, and leaves out the meds hidden here. Activity still charts them under their own class, a Quiet med's doses under Supplement.",
        "Split Days at Noon",
        "Shows morning and evening doses as two halves of each day. When off, a dose logged at any time counts toward the whole day.",
        "Nothing to Share",
        "The file picker could not be opened.",
        "The share sheet could not be opened.",
        "Camera Off",
        "Allow Piru to use the camera in Settings to scan their code.",
        "This phone has no camera. Let them scan your code, then send you a session.",
        "The camera could not be started.",
        "The Swift runtime, Foundation and Dispatch, which run Piru on Android.",
        "Skip, which runs Piru's Swift code on Android. Piru's changes to it are in android/vendor in its repository.",
        "Kotlin, AndroidX, Jetpack Compose, Coil, ZXing, Material Symbols, swift-crypto, swift-asn1, swift-jni and swift-android-native.",
        "ICU, the Unicode data behind dates, numbers and text on Android.",
        "curl, part of Foundation's networking on Android.",
        "BoringSSL, part of Foundation's networking on Android.",
        "commonmark-java. Copyright © Robin Stocker.",
        "The folder picker could not be opened.",
        "The backup folder could not be reached.",
        "Folder",
        "Back Up Now",
        "Piru can no longer reach this folder. Choose it again to keep backing up.",
        "Choose Another Folder…",
        "Turn Off Folder Backup",
        "Back Up to a Folder…",
        "Pick a folder, on this phone or in Google Drive, Dropbox or another cloud app, and Piru saves an encrypted copy of your journal there each time you leave the app. Only your passphrase opens it, and the cloud app does the uploading: Piru itself never sends it anywhere. To restore on a new phone, choose the same folder here.",
        "Saved each time you leave the app, encrypted with your passphrase. Turning this off leaves the last backup in the folder.",
        "Backup Found",
        "This folder already holds a Piru backup. Enter its passphrase to merge it with your journal; later backups use the same passphrase.",
        "The backup was merged with your journal.",
        "That passphrase didn't open the backup. Try again.",
        "Report a Problem",
        "Create Report",
        "One file with the app and Android versions, the phone model, how Piru's recent runs ended, any crash traces and Piru's own log. It holds nothing from your journal, and it leaves your phone only if you send it.",
        "#bug-reports on Discord",
        "Open a GitHub Issue",
        "How to Report a Problem",
        "Where to Send It",
        "Attach the file and say what you were doing when it went wrong.",
        "The report could not be written.",
        "Piru Closed Unexpectedly",
        "A report helps fix it. It holds how Piru closed and its own log, nothing from your journal, and you choose where it goes.",
        "Piru Couldn't Set Up Its Substance Library",
        "Setting up the substance library needs %@ of free space on this phone. Free up some space, then try again. Your journal is untouched.",
        "The substance library couldn't be copied onto this phone (%@). Your journal is untouched.",
        "This copy of Piru is missing its substance library. Installing Piru again from its release page restores it and keeps your journal.",
        "Try Again",
        "Curve Scale",
        "Dose Strength",
        "Largest Dose, 7 Days",
        "Largest Dose, 30 Days",
        "Largest Dose, 90 Days",
        "Largest Dose Ever",
        "^[%lld dose](inflect: true)",
        "^[%lld staged dose](inflect: true)",
        "Shows the staged doses",
        "Typical estimate",
        "A meal delays **%@** by %@",
        "A snack delays **%@** by %@",
        "A typical delay for oral doses. No food study has measured **%@** itself.",
        "%@ Custom",
        "Food doesn't delay **%@**",
        "Food doesn't delay these doses",
        "A meal delays ^[%lld dose](inflect: true) by up to ~%@",
        "A snack delays ^[%lld dose](inflect: true) by up to ~%@",
        "Empty stomach",
        "Light snack",
        "Full meal",
        "Fasted",
        "Snack",
        "Meal",
        "Stomach",
        "Stomach: %@",
        "Food",
        "Score",
        "Best",
        "Game over",
        "Leave the game",
        "Drag to fly, double-tap to roll",
        "Wide!",
        "Wider!",
        "Wingmen!",
        "Shields!",
        "Extra roll!",
        "Bomb!",
        "Laser!",
        "Snake charmed!",
        "Speed!",
        "Ghost!",
        "Magnet!",
        "Slow-mo!",
        "Maze!",
        "Rivals!",
        "Time attack!",
        "Paused",
        "Pause the game",
        "Glyph",
        "Resume the game",
        "Normal",
        "Lunatic",
        "Five lives, slower fire, a lazier snake.",
        "The arcade as it was made to play.",
        "Faster, meaner, and it pays half again.",
        "The top difficulty. Pays double.",
        "Hull",
        "Plating",
        "Arsenal",
        "Rolls",
        "Trigger",
        "Laser",
        "Payload",
        "Capacity",
        "Magnet",
        "Lucky",
        "Bounty",
        "Head start",
        "Escort",
        "Armored escort",
        "Bubble",
        "One more life to start with.",
        "A hit that keeps your power-ups. Refills every third wave.",
        "One more bomb to start with, and after every life.",
        "One more roll, every life.",
        "Fire a little faster.",
        "The laser lasts two seconds longer.",
        "Missile blasts reach a fifth further.",
        "Your shield holds one more layer.",
        "Catch capsules from further off.",
        "The rare heart turns up more often.",
        "Bursting the fruit pays 1,000 more.",
        "Take off with a three-way spread.",
        "Take off with both wingmen.",
        "Wingmen always arrive shielded.",
        "Take off inside a shield.",
        "Shield",
        "Wider",
        "Wingmen",
        "Missiles",
        "Pierce",
        "Orbitals",
        "Two rolls",
        "Quick trigger",
        "Long laser",
        "Sleepy snake",
        "Your next two hits keep your power-ups.",
        "A bubble that takes a hit.",
        "One more step of spread.",
        "Two ships on your flanks.",
        "Homing rockets that burst.",
        "Shots go through their first enemy.",
        "Orbs that circle you and swat bullets.",
        "Two more rolls now.",
        "Fire 15% faster for the run.",
        "Lasers last three seconds longer.",
        "The snake moves 15% slower.",
        "Slow",
        "Fast",
        "Drag speed",
        "Enemy bullets",
        "Slower bullets start with the next run. A run with them sets no best.",
        "Drag anywhere to fly. The ship follows your finger from a little way off.",
        "Your ship fires on its own. Shoot down the invaders!",
        "Double-tap to roll: nothing can hit you while you spin. Hold another finger to focus: slower, tighter, hitbox showing.",
        "Catch the capsule. Shoot it first and it turns into the next power-up.",
        "The blinking square is the snake's fruit. Shoot it… if you dare.",
        "Now the snake hunts you! Catch the heart to calm it, or lead it into its own tail.",
        "That's everything! The first boss waits on wave 6. Good luck.",
        "Resume",
        "New run",
        "Daily run",
        "Today's best %@",
        "Hangar",
        "Trainer",
        "How to play",
        "Easier",
        "Harder",
        "Best %@",
        "Cleared",
        "%lld coins",
        "Coins come from every run. What they buy starts with your next one.",
        "Level %lld of %lld",
        "Buy for %lld coins",
        "Bought",
        "Practice anything. No coins, no best.",
        "Earlier wave",
        "Later wave",
        "Wave %lld",
        "Every sixth wave is a boss: Bitjelly on 6, the Abductor on 12, Ryūjin on 18, and Orochi on 24.",
        "Invincible",
        "Endless rolls",
        "Full power",
        "Full power: five-way, wingmen, missiles, orbitals and three shields. Bosses arrive furious.",
        "Pick a boost",
        "Bitjelly, the Abductor, Ryūjin and Orochi all fell.",
        "Spells captured",
        "Grazes",
        "Best multiplier",
        "Finish",
        "Loop 2",
        "Loop 2!",
        "Rush cleared",
        "Downed by",
        "Score %lld",
        "New best!",
        "Trainer run",
        "Share today's run",
        "Play again",
        "Bitjelly",
        "The Abductor",
        "Ryūjin",
        "Orochi",
        "Lesson",
        "Wave",
        "Plating!",
        "The Abductor!",
        "Ryūjin!",
        "Orochi!",
        "Spell Card Bonus!",
        "Bonus Failed",
        "Rush cleared!",
        "Jelly Sign 「Pulse of the Deep」",
        "Sting Sign 「Thousand Tendrils」",
        "Brood Sign 「Parade of Little Jellies」",
        "Dragon Sign 「Coiling Heavens」",
        "Storm Sign 「Rain of the Dragon King」",
        "Tide Sign 「Ebb and Flow」",
        "Serpent Sign 「Eight Valleys, Eight Hills」",
        "Sake Sign 「Eight Vats of Sake」",
        "「Kusanagi」",
        "Abduct Sign 「Close Encounter」",
        "Saucer Sign 「Crop Circles」",
        "「Mothership Down」",
        "the Abductor's hull",
        "a laser curtain",
        "Ryūjin's coils",
        "Orochi's jaws",
        "Orochi's breath",
        "the Abductor's bullets",
        "Ryūjin's storm",
        "Orochi's venom",
        "Graze bomb!",
        "Bomb +1!",
        "Deathbomb!",
        "Bomb",
        "Graze %lld",
        "Hold another finger to focus",
        "the invaders, landing",
        "a saucer's tractor beam",
        "a diving invader",
        "one of Bitjelly's brood",
        "a red raider",
        "the snake",
        "a rival snake",
        "Bitjelly herself",
        "an invader's bomb",
        "Bitjelly's bullets",
        "a stray bullet",
        "Missiles!",
        "More missiles!",
        "Piercing!",
        "Deeper!",
        "Orbitals!",
        "More orbitals!",
        "Plating held!",
        "A snake",
        "A greedy snake!",
        "A shy snake",
        "A vengeful snake!",
        "Calm again!",
        "Rename Tab",
        "Tab name",
        "Use Original Name",
        "Leave it empty to use the original name.",
        "Tabs",
        "In the Tab Bar",
        "Add a Tab…",
        "Up to four tabs, plus Search.",
        "The tab bar is full. Remove a tab to add another.",
        "At least one tab besides Search stays in the bar.",
        "Search always sits at the end of the tab bar.",
        "Screens",
        "English Substance Names",
        "Show substances by their English names instead of the names used in your language. Search finds both.",
        "None of the chosen substances have a modeled curve in this range",
        "Hides the elimination curve",
        "Nothing active now",
        "peak %@ to %@",
        "effects end around %@",
        "and %lld more",
        "Next dose",
        "Record",
        "Dose time",
        "Options",
        "Info",
        "Check %@",
        "Interval presets",
        "Ki ceiling",
        "New tag",
        "^[%lld interaction](inflect: true) detected",
        "Log ^[%lld Item](inflect: true)",
        # SubstanceCategory.classSummary (extractor-invisible LocalizedStringResource)
        "Agonists at the 5-HT2A receptor. That single action reshapes perception, thought and the sense of self. The family splits by chemistry: phenethylamines, tryptamines, and the ergolines LSD belongs to.",
        "Block the NMDA glutamate receptor, uncoupling perception from the body that reports it. The effect scales sharply with dose, from analgesia through anesthesia.",
        "Act at the κ-opioid receptor rather than 5-HT2A, which is why the experience is nothing like a classical psychedelic: dysphoric, disorienting, and usually brief.",
        "Block muscarinic acetylcholine receptors. Unlike psychedelics they produce true hallucinations, things that are not there and are not recognized as unreal, alongside amnesia and a narrow margin to toxicity.",
        "Agonists at the µ-opioid receptor: analgesia, warmth and sedation, and depressed breathing by the same mechanism. Tolerance to the first outpaces tolerance to the last, which is what makes the margin narrow.",
        "Positive allosteric modulators at GABA-A. They amplify the brain's own inhibitory signal rather than acting on their own. That ceiling is why they are relatively safe alone and dangerous with anything else that sedates.",
        "Bind the α2δ subunit of voltage-gated calcium channels, reducing excitatory transmitter release. Not GABAergic despite the name.",
        "Release serotonin, along with dopamine and noradrenaline: warmth, closeness and emotional openness rather than the perceptual change of a psychedelic. Most are amphetamines with a methylenedioxy ring.",
        "Act at the CB1 receptor. The phytocannabinoids are partial agonists with a natural ceiling; the synthetic ones are full agonists without it, which is the whole of the difference in risk.",
        "A functional grouping rather than a mechanistic one: compounds taken for cognition, with radically different pharmacology and, mostly, thin human evidence.",
        "Positive allosteric modulators of the AMPA glutamate receptor. The high-impact ones carry convulsant liability; the low-impact ones are safer and weaker.",
        "Promote wakefulness without the dopaminergic surge of a classical stimulant. Mechanism is still argued over; the effect is alertness without much euphoria.",
        "Slow central nervous system activity, mostly through GABA. Their doses add up with each other in a way that is easy to underestimate.",
        "Block the orexin receptors that hold wakefulness in place, rather than enhancing GABA. They add next-day sedation with other depressants but not brainstem respiratory depression.",
        "Raise serotonin, noradrenaline or dopamine signalling over weeks rather than hours. The class matters here mostly for what it blocks or stacks with.",
        "Block dopamine D2 receptors, and usually several serotonin receptors alongside. Sedating, and a common blunting agent for other substances.",
        "Block histamine H1 receptors. The first-generation ones cross into the brain and are strongly anticholinergic, which is why they sedate and, in quantity, deliriate.",
        "Vitamins, minerals, amino acids and plant preparations. Pharmacologically a mixed bag, and the place where interactions are most often assumed to be absent.",
        "Short chains of amino acids acting at hormone or growth-factor receptors. Almost all are injected, and almost none have long-term human data.",
        "Damp excessive neuronal firing, by sodium-channel block, GABA enhancement or SV2A binding depending on the drug.",
        # Skins
        "Piru",
        "Soft pink, hot pink, liquid glass",
        "ely.pink",
        "Night and pink, stickers and pixels",
        "Tsuki",
        "Deep purple night, a sleeping moon",
        "Starfield",
        "Steel blue and gold under a thousand stars",
        "Jellyfish",
        "Deep water, bioluminescence, jellyfish",
        "Graphite",
        "Neutral grays, nothing moving",
        "Linen",
        "Warm paper and charcoal, quiet",
        "Slate",
        "Cool blue-gray, quiet",
        "Paper Garden",
        "Washi, raked sand, sakura",
        "Aurora",
        "Fireflies over a dark meadow",
        "Hanabi",
        "A night sky, five suits, fireworks",
        "Selenia",
        "Engraved gold, a plum night, a turning wheel",
        "Kaleidoscope",
        "Fractal",
        "Halls",
        "Detail",
        "Line",
        "Hex Color",
        "Random Seed",
        "Pattern",
        "Colors",
        "Shifting Colors",
        "Seed",
        "Blur",
        "Star Nest, which the Kaleidoscope skin's light follows. Copyright © Pablo Roman Andrioli.",
        "Mirrors",
        "One",
        "Four",
        "Six",
        "Speed",
        "Melt",
        "Reset Pattern",
        "Any word grows its own pattern, and the same word always grows the same one.",
        "Gatsby",
        "Irie",
        "Black lacquer, gold leaf, a city after dark",
        "Emerald velvet, gold foil, red, gold and green",
        "Yuki",
        "Periwinkle, snow and frost",
        "Hebi Arcade",
        "Neon City on a CRT",
        "Kumo",
        "A sky that follows the day",
        "dose.wiki",
        "Plum and fuchsia, from the open encyclopedia",
        "In partnership with dose.wiki ↗",
        "A skin changes the app's colors, cards, and type. Your substance colors, the timeline, and every chart stay as they are.",
        "Follow System",
        "Light Mode",
        "Dark Mode",
        "Every skin has a light and a dark side. Follow System switches with iOS.",
        "Decorations",
        "Stars, hearts, and stickers behind everything. Off automatically with Reduce Motion.",
        # Quick-log Edit sheet
        "New Drink…",
        "Add Favorite…",
        "Add Favorite",
        "Add Preset…",
        "Star a substance to keep it in your quick-log favorites.",
        # Brand picker IR/XR grouping
        "Unbranded",
        "Immediate-release",
        # Branded formulations section on substance detail
        "Branded formulations",
        "Substance default",
        "Doses stay the substance's own. Only the duration curve changes.",
        # Injection Levels tool
        "Injection Levels",
        "Project hormone levels from injectable esters",
        "Injectable ester data isn't available in this build.",
        "Hormone",
        "Ester",
        "No specific ester",
        "From your log",
        "Manual schedule",
        # Injection Levels mL conversion + schedule origin
        "Vial concentration",
        "%lld injections logged in mL are converted at this strength",
        "%lld injections are logged in mL — enter the vial strength to include them",
        "Projected from today",
        "Projected from today, continuing from your log",
        # Injection Levels copy trim + start toggle
        "%lld mL injections converted at this strength",
        "%lld injections are in mL. Enter the vial strength to include them.",
        "Start from your log",
        "Starts at today's level from your log. Next dose one interval after your last.",
        "Starting level",
        "The level in your body today, if any. First dose today.",
        "An injected ester releases slowly from the oil depot, splits into the free hormone, and clears. The curve models that from your doses.",
        "No injectable ester data in this build.",
        "Lab calibration",
        "Add a blood test to fit the curve to you. The band narrows.",
        "Use my lab results",
        "Height and shape fit to your results. Terminal release %@.",
        "Height fit to your result. A second test on another day fits the shape too.",
        "Fit shape as well as height",
        "Adjust if you run higher or lower than average. A blood test replaces this with a fit.",
        "%@× faster than average",
        "%@× slower than average",
        "Your own lines. Piru sets no target.",
        "Sources",
        "An estimate from your logged injections, not a lab result. Piru never suggests a dose or target.",
        "Adjust if your levels run higher or lower than average, or add a blood test instead.",
        "Draw blood midway between injections, or just before the next one for undecanoate.",
        "Note the time since your last injection when blood is drawn: peak and trough levels differ widely.",
        "The Endocrine Society and WPATH SOC8 range for masculinizing testosterone. Your clinician's or lab's range comes first.",
        "Older studies used radioimmunoassay, which reads higher than modern LC-MS/MS.",
        "Testosterone curves are fit from label and primary-literature half-lives; the band stays wide until your lab results calibrate it.",
        "Subcutaneous and intramuscular reach similar levels (196 vs 190 pg/mL head-to-head), so one curve serves both (Herndon 2023; Misakian 2025).",
        "Parameters from estrannaise.js (MIT), checked against the literature",
        "Enter it in your lab's unit. Stored in %@.",
        "%lld injections from your log",
        "Every",
        "Estimated %@ level",
        "Estimated level over time",
        "Ranges from about %lld to %lld %@ across the cycle",
        "Estimated trough",
        "Estimated peak",
        "Time in range",
        "of the cycle, between your lines",
        "An injected ester releases slowly from an oil depot, is cleaved to the free hormone, then cleared. This curve models that from your doses.",
        "It estimates a level from doses you enter — it never recommends a dose or a level to aim for. Add lab results to calibrate it to you.",
        "Estradiol",
        "Testosterone",
        "Calibrate to your lab results",
        "Uncalibrated",
        "1 result",
        "Calibrated · %lld results",
        "Add a blood test to pin this curve to your own levels. The band narrows once you do.",
        "Add lab result",
        "Reference lines",
        "Low line",
        "High line",
        "Lines you choose to see — not a target the app sets.",
        "Where these numbers come from",
        "Older lab data used radioimmunoassay; modern LC-MS/MS reads lower. Calibrating to your own results absorbs whichever assay your lab uses.",
        "Parameters from estrannaise.js (MIT), cross-checked against primary literature",
        # Injection Levels calibration + esters
        "Subcutaneous injection reaches levels close to intramuscular for these esters — 196 vs 190 pg/mL in one head-to-head — so the same curve serves both routes (Herndon 2023; Misakian 2025).",
        "More on injectable estradiol dosing (diyhrt.info)",
        "Population curves scatter widely between people, so uncalibrated numbers are a starting point, not a reading. A blood test pins the height to you; two on different days pin the shape as well. Retesting after any change — dose, ester, interval, injection site — keeps the fit honest, because one measurement can't tell a high peak from a slow decline.",
        "Personal calibration",
        "Set from my lab results",
        "Amplitude and shape both fit to your results — your terminal release ran %@.",
        "faster than the population (%@×)",
        "slower than the population (%@×)",
        "Amplitude fit to your result. Add a second test on a different day and the curve's shape fits too.",
        "Fit the curve's shape, not just its height",
        "Nudge this if you run higher or lower than average. A blood test replaces it with a fit to your own levels — far better than a guess.",
        "Enter the concentration. A volume alone isn't a dose.",
        "1M",
        "3M",
        "6M",
        "Edit concentrations…",
        "Concentrations",
        "New concentration",
        "Edit concentration",
        "Concentration emoji",
        "Name (e.g. EV 40)",
        "Draw date",
        "Serum level",
        "Included in calibration",
        "Excluded from calibration",
        "Your result is stored in %@; enter it in whichever unit your lab reported.",
        # Library "Yours" card
        "Yours",
        "Favorites, colors, and the substances you added.",
        "Star a substance to keep it here",
        "Substances you added or customized",
        # Settings hints, daily progress, colors, plot labels
        "Backups, export & import are under Tools › Data & Backup; preferences are under Settings.",
        "That's everything today — %lld days and counting",
        "Scale by Dose Strength",
        "· %lld of %lld",
        "%lld of %lld logged today",
        "Edit Dose Times…",
        "A color for every substance you log",
        "^[%lld substances](inflect: true) with a color",
        "Export, import, and encrypted backups",
        "Which source wins when they disagree.",
        'Cocaethylene adds extra strain on the heart and liver beyond cocaine alone, so this combination is harder on your body. (The widely-repeated "18–25× sudden death" figure is not supported by the evidence, but the added cardiac and liver strain is real.)',
        "Your ALDH2 variant clears acetaldehyde (the first, toxic by-product of alcohol) slowly, so it builds up and lingers. That build-up *is* the flush, racing heart, and nausea, and it's a Group 1 carcinogen (IARC): for flush-reactive drinkers each drink carries more long-term throat and esophageal cancer risk. Less alcohol means less acetaldehyde. There's no amount that clears as cleanly as it does for others.",
        "Tap a dot to name it",
        "Name on plot",
        "%@, this substance",
        "%@, measured in the same study",
        # Unified timeline
        "Compress empty time",
        "Effect curves",
        "How strongly effects are felt over time",
        "Body load (PK)",
        "How much is estimated to remain in your body",
        "Display Options",
        # Reports & Export hub
        "Reports",
        "Export sessions, generate clinical reports",
        "Latest",
        "By Date",
        "Select sessions",
        "Select Sessions",
        "Clinical Report",
        "Key findings, medication summary, dose trends — for your doctor",
        "Session Images",
        "Stitched Image",
        "All selected sessions in one tall image",
        "Plain-text session data, for notes, AI, or records",
        "No entries in this range",
        "· %lld entries",
        "%lld sessions as individual images",
        "Sessions in this range as individual images",
        "No sessions yet",
        "Enters dopamine (DAT), norepinephrine (NET), and serotonin (SERT) nerve terminals and reverses their transporters, releasing all three monoamines. Also agonizes TAAR1 and acts at VMAT2 to redistribute vesicular monoamines into the cytosol.",
        "When it peaks",
        "Worst around %@",
        "%lld hours",
        "From a trial that stopped 57 people abruptly after a year or more of daily use and assessed them every day. Longer-acting drugs peak later because the drug is still leaving your system; active metabolites (diazepam, chlordiazepoxide, clonazepam) push it later still. When symptoms *start* is not shown because no source survives checking — the figures in circulation land at or after the measured peak, which cannot be right.",
        "Peak timing: Rickels K, et al. Long-term therapeutic use of benzodiazepines. I. Effects of abrupt discontinuation. Arch Gen Psychiatry. 1990;47(10):899-907.",
        "Symptom groups and drug classes: Navarrete F, et al. Benzodiazepine Dependence: Clinical and Molecular Aspects, Preventive Strategies and Therapeutic Approaches. Int J Mol Sci. 2026;27(3):1430.",
        "Both raise serotonin, so serotonin syndrome is possible (agitation, tremor, sweating, a racing heart), most likely in the first weeks. This pairing is prescribed and monitored on purpose; SSRIs do not raise lithium levels.",
        "Both raise serotonin, so serotonin syndrome is possible (agitation, tremor, sweating, a racing heart), most likely in the first weeks. This pairing is prescribed and monitored on purpose; SNRIs do not raise lithium levels.",
        "A large serotonin load on top of lithium's own. The lithium label names tramadol and fentanyl in this group; serotonin syndrome can start within hours.",
        "MAOIs block the enzyme that clears serotonin, so the load builds instead of levelling off. Serotonin syndrome is the risk; MAOIs do not raise lithium levels.",
        "Of 62 reports of this combination, 47% described a seizure and 39% involved medical attention, against none of 34 reports for lamotrigine. Self-reported, so the rate is not a measured one, but no other pairing shows a signal like it.",
        "MDMA releases serotonin in bulk and lithium adds to it, so serotonin syndrome is the main risk. Seizures are reported for lithium with classic psychedelics; MDMA has not been looked at the same way.",
        "Source: the Ashton Manual's equivalence table, which calls these doses approximate and notes that not every clinician agrees with them.",
        "One of these is from the Ashton Manual's equivalence table; the other is not in it and is not sourced elsewhere. Equivalences are approximate either way.",
        "Which class this belongs in is argued over; the label is the conventional one.",
        "Noradrenaline reuptake inhibitor",
        "Serotonin modulator and stimulator",
        "Blocks the noradrenaline transporter and leaves the other two. In the prefrontal cortex that same transporter is what clears dopamine, so the effect there is not as purely noradrenergic as the name reads.",
        "Blocks serotonin reuptake and acts on several serotonin receptors directly, agonist at some and antagonist at others. The receptor work is what separates it from an SSRI, not the transporter block they share.",
        "%lld–%lld days",
        "%lld–%lld hours",
        "RCT, n = %lld",
        "n = %lld",
        "n = %lld, underpowered",
        "%lld RCTs",
        "%lld trials",
        "1 RCT (n = %lld) + open study (n = 282)",
        "%@ (transdermal)",
        "Transdermal fentanyl is dosed in micrograms per hour — a rate, not a mass, so it shares no unit space with the mg-based table (CDC gives 2.4 MME per mcg/hr). Absorption also changes with heat and other factors.",
        "Buprenorphine is a partial agonist with a ceiling on its effect on breathing, so risk doesn't scale the way a full agonist's does. CDC excludes it from MME entirely and says it should not be counted toward a daily total.",
        "<1% elemental",
        "Curated",
        "curated entry",
        "Crisis resources, safety basics, and what's active right now.",
        "Details & sources",
        "Select Month",
        "Opens month picker",
        "Set up your daily medications and supplements",
        "Data from peer-reviewed literature, FDA labels, and community databases. Not medical advice — talk to a doctor before making decisions about substance use.",
        "Includes %lld min of workout, which the dose rows leave out",
        "Connect once to pull your body weight, heart rate, and blood pressure from Health — all read-only, on your device. Workouts come too, only so a run isn't read as a dose's effect.",
        "Heart rate %lld falling to %lld beats per minute",
        "Heart rate %lld beats per minute, no clear change",
        "overlaps %@",
        "Downstream",
        "No half-life data",
        "Known allergy to it",
        "With an MAOI, or within 14 days of one",
        "With other CNS depressants",
        "With a strong CYP3A4 inhibitor",
        "With a QT-prolonging drug",
        "With a live vaccine",
        "With a nitrate or a guanylate cyclase stimulator",
        "With an anticoagulant",
        "Existing respiratory depression",
        "During an acute asthma attack",
        "Bowel obstruction",
        "Active bleeding",
        "Liver disease",
        "Kidney disease",
        "Anuria",
        "Recent heart attack or heart surgery",
        "Uncontrolled high blood pressure",
        "Heart rhythm disorder",
        "Heart failure",
        "Seizure disorder",
        "Narrow-angle glaucoma",
        "Urinary retention",
        "Adrenal insufficiency",
        "Systemic fungal infection",
        "Porphyria",
        "Pheochromocytoma",
        "Untreated thyroid disease",
        "Breastfeeding",
        "Children",
        "Eating disorder",
        "Myasthenia gravis",
        "Sleep apnea",
        "Smoking over the age of 35",
        "During low blood sugar",
        "Low potassium",
        "High potassium",
        "Personal or family history of thyroid cancer",
        "Marked anxiety or agitation",
        "Around surgery",
        "^[%lld group](inflect: true)",
        "Drug Classes",
        "What the members of a family share",
        "No Classes",
        "^[%lld other substance](inflect: true)",
        "^[%lld more combination](inflect: true)",
        "Patterns",
        "Log doses to see your patterns",
        "Days used, cumulative exposure, dose trend, and overlap — for you or your doctor",
        "Days used, exposure, dose trend, and overlap",
        "Nothing to Summarize",
        "Nothing logged in this range.",
        "A record and a model, not medical advice. Exposure uses clinical equivalents where they're established, and the substance's typical dose otherwise.",
        "Days used",
        "How often, across this range",
        "of %lld days",
        "of days",
        "longest break",
        "since last",
        "Cumulative exposure",
        "Total taken this range, in each substance's clinical or common-dose unit",
        "Benzodiazepines ≈ %@ mg diazepam-eq/day",
        "Opioids: peak day ≈ %@ MME",
        "below the CDC 50 MME/day reference",
        "at or above the CDC 50 MME/day reference",
        "at or above the CDC 90 MME/day reference",
        "Average %@ MME/day over the range",
        "%@: %@ %@ total",
        "Dose trend",
        "Whether your typical dose has moved over this range",
        "steady",
        "rising",
        "falling",
        "%@: dose %@, %@",
        "Active together",
        "Hours two substances were both in your body at once",
        "%@ and %@: %@ active together",
        "MME",
        "mg diazepam-eq",
        "common doses",
        "In your body over time",
        "Estimated amount still circulating, each line a share of its own peak",
        "How much of each substance has been circulating, day by day",
        "Nothing to Model",
        "None of your logged substances in this range have a modeled elimination curve.",
        "A model estimate, not a measurement. What's in your body and what you feel don't always line up.",
        "Nothing in your body at this time",
        "Your streak and this month's rate",
        "When and how much you log",
        "How body-load has moved over time",
        "Receptor load over time",
        "Receptor Load",
        "How hard each mechanism has been driven, relative to your recent baseline",
        "How hard each mechanism has been driven over time",
        "None of your logged substances in this range drive a modeled mechanism.",
        "A predicted relative load from your logged doses, not a measurement. It's a model of receptor drive, not of how you feel.",
        "Nothing driven at this time",
        "Toggles this mechanism's line",
        "Steady state",
        "Where a regular dose settles, from your own cadence",
        "No Steady Cadence Yet",
        "Steady state needs a regular schedule. Log a substance on a consistent cadence and its plateau appears here.",
        "A projection from your median dose and spacing, assuming you keep that cadence and linear kinetics. Body content in the dose's units, not a plasma level.",
        "Plateau",
        "Buildup",
        "Reaches",
        "Between doses",
        "about daily",
        "about every 2 days",
        "<1 day",
        "clears, no buildup",
        "every ~%lld h",
        "every ~%@ days",
        "Accumulation curve for %@",
        "Plateaus around %@, %@× one dose, reached in %@",
        "Clears between doses; each peaks around %@",
        "%@ now at %@ %@",
        "%@ now at %@",
        # Usage toolbar filter + substance sheet.
        "All Substances",
        "Substances (%lld)",
        "Select All",
        "Deselect All",
        # Custom units.
        "Custom Units",
        "No Custom Units",
        "Add Custom Unit",
        "Edit Custom Unit",
        "unit",
        "1 %@ =",
        "Unit label (e.g. capsule)",
        'This substance already has a "%@" unit.',
        "Logs in this unit convert to the mass automatically.",
        # Cannabis presets.
        "Standard joint",
        "Standard THC unit",
        "Edit Presets…",
        "Edit Preset",
        "Preset name (e.g. cart session)",
        "There’s already a preset named “%@”.",
        "Amounts are milligrams of THC, not the weight of the flower.",
        "A standard joint is 7 mg, close to the median THC measured in joints people donated in Barcelona. A standard THC unit is 5 mg, a unit proposed for every product and way of taking it.",
        "Built In",
        "Preset: %@",
        "Choose preset",
        "Opens your presets",
        'Define a unit like "1 capsule = 30 mg" and it appears in the dose picker for that substance. Log half a capsule, get 15 mg.',
        # Approximate-dose flag.
        "Approximate amount",
        "Shows the dose with a ~; the estimate still drives the curves.",
        "approximately %@ %@",
        # Unknown-dose flag.
        "Unknown amount",
        "unknown amount",
        "Logs the dose with no number; it stays out of curves, totals, and tolerance.",
        "Logged with no number, so it stays out of curves, totals, and tolerance.",
        "Can't tell if this separator marks decimals or thousands. Please retype the amount.",
        # Label scanner.
        "Scan a label",
        "Close scanner",
        "Point at the medication name or its barcode",
        "Point at a barcode or label, then tap a highlighted area",
        "Resolving…",
        "Add to Log",
        "Scan Again",
        "No match",
        "Point the camera at the printed drug name.",
        "Camera Access Needed",
        "Scanning Unavailable",
        "Enable camera access in Settings to scan medication labels.",
        "Label scanning isn't available on this device.",
        # Strings the extractor misses.
        "Estimates from primary literature.",
        "Suppresses the enzyme that makes serotonin, so recovery takes weeks.",
        "%@ acts through %@. The pharmacology below is %@'s.",
        "Off-Target Effects",
        "Significant",
        "Limited",
        "Minor",
        "Real but bounded",
        "Not clinically dominant",
        "How Long It Stays",
        "Elimination half-life, not how long you feel it.",
        "Metabolite of the above",
        "Drug Class",
        "The rest of the family",
        "Selective serotonin reuptake inhibitor",
        "Serotonin–noradrenaline reuptake inhibitor",
        "Noradrenaline–dopamine reuptake inhibitor",
        "Tricyclic antidepressant",
        "Monoamine oxidase inhibitor",
        "Serotonin antagonist and reuptake inhibitor",
        "Noradrenergic and specific serotonergic antidepressant",
        "Blocks the serotonin transporter and little else, which is why its effects and its side effects are both mostly serotonergic.",
        "Blocks serotonin and noradrenaline reuptake together. The noradrenaline share grows with dose, so a low dose can behave much like an SSRI.",
        "Blocks noradrenaline and dopamine reuptake and leaves serotonin alone, which puts it at the activating end of the family.",
        "Blocks serotonin and noradrenaline reuptake like an SNRI, and also histamine, muscarinic and α₁ receptors. That extra binding is the sedation, the dry mouth, and the narrow margin in overdose.",
        "Blocks the enzyme that breaks monoamines down, rather than the transporters that recycle them, so all three rise. The tyramine restriction and the long interaction list both follow from that.",
        "Blocks 5-HT₂A while weakly inhibiting serotonin reuptake. The receptor block dominates at low doses, which is why trazodone reached far more people as a sleep drug than as an antidepressant.",
        "Raises noradrenaline and serotonin release by blocking the α₂ autoreceptors that normally brake it, instead of blocking reuptake. The H₁ block alongside it is the sedation and the appetite.",
        "Approved uses",
        "Boxed warning",
        "Fewer",
        "Dose sources",
        "In use",
        "About metabolites",
        "Compare all %lld sources",
        "%@ · %lld sources",
        "Every bar is drawn on the same scale. Piru shows the source you rank highest.",
        "%@ · %@ · %lld sources",
        "Buccal",
        "More actions",
        "Computed from the molecular structure (PubChem, NPS-DataHub) rather than measured in a lab.",
        "Recreational doses, not a prescribed amount",
        "%lld studies",
        "No effect timeline for this substance and route.",
        "%@ stays active in your body long after %@ itself is gone.",
        "About %@× %@'s activity at the %@.",
        "About %@× %@'s activity, by one measurement.",
        "About %@× as strong as %@, dose for dose.",
        "About as strong as %@ at the %@.",
        "Also measured at %@× %@'s %@ at the %@. A lab measurement, not clinical potency.",
        "Also measured at %@× %@'s %@. A lab measurement, not clinical potency.",
        "Effects can outlast the duration above — %@ clears much more slowly than %@.",
        "Measured at %@× %@'s %@ at the %@. A lab measurement, not clinical potency.",
        "Measured at %@× %@'s %@. A lab measurement, not clinical potency.",
        "Molecule for molecule, %@ is about %@× as strong as %@, but how much of a dose converts isn't recorded here.",
        "Molecule for molecule, %@ is about %@× as strong as %@, but only about %@%% of a dose becomes it.",
        "Molecule for molecule, %@ is about as strong as %@.",
        "Molecule for molecule, about %@× as strong as %@.",
        "What your body makes from this dose. Not a measured level.",
        "Your body turns %@ into %@, which is active too.",
        "Also Active",
        "Made by",
        "Share of dose",
        "Effects can outlast the duration above — %1$@ clears much more slowly than %2$@.",
        "About as strong as %@, dose for dose.",
        "About %1$@× as strong as %2$@, dose for dose.",
        "%1$@ stays active in your body long after %2$@ itself is gone.",
        "Molecule for molecule, %1$@ is about %2$@× as strong as %3$@ — but how much of a dose converts isn't recorded here.",
        "Molecule for molecule, %1$@ is about %2$@× as strong as %3$@ — but only about %4$@% of a dose becomes it.",
        "Molecule for molecule, %1$@ is about as strong as %2$@.",
        "Molecule for molecule, about %1$@× as strong as %2$@.",
        "How much of this you make is partly genetic — the same dose produces noticeably more in some people than others.",
        "About as strong as %1$@ at the %2$@.",
        "About %1$@× %2$@'s activity at the %3$@.",
        "About %1$@× %2$@'s activity, by one measurement.",
        "Acts differently from %@, not simply stronger or weaker.",
        "Your body turns %1$@ into %2$@, which is active too.",
        "A binding-affinity measurement, not clinical potency.",
        "A lab measurement, not clinical potency.",
        "How strong it is compared to %@ hasn't been established.",
        "binding affinity",
        "activity",
        "Measured at %1$@× %2$@'s %3$@ — a lab measurement, not clinical potency.",
        "Also measured at %1$@× %2$@'s %3$@ — a lab measurement, not clinical potency.",
        "Measured at %1$@× %2$@'s %3$@ at the %4$@ — a lab measurement, not clinical potency.",
        "Also measured at %1$@× %2$@'s %3$@ at the %4$@ — a lab measurement, not clinical potency.",
        "Opens this substance in the library.",
        "%@ days",
        "µ-opioid receptor",
        "\u03ba-opioid receptor",
        "\u03b4-opioid receptor",
        "serotonin transporter",
        "norepinephrine transporter",
        "dopamine transporter",
        "GABA-A receptor",
        "NMDA receptor",
        "nicotinic receptor",
        "The file is missing a required field: %@.",
        "The file has an empty value for a required field: %@.",
        "The file isn't valid JSON.",
        "The file has an unexpected value at: %@.",
        "Active Now",
        "Dose options",
        "Opens full size",
        "Calibrated",
        "%lld min later",
        "%lld h later",
        "Weakest input",
        "Releaser",
        "Reference dose",
        "Species",
        "µ-opioid drive",
        "GABA-A drive",
        "What the simulation is actually computing, and why rate matters more than amount.",
        "A releaser's output is limited by the vesicular dopamine still in store, and is suppressed further if a reuptake blocker is also on board. A blocker is not store-limited — it raises dopamine by slowing clearance rather than by pushing transmitter out. The two are handled by different code paths, not by one shared knob.",
        "What you feel is a gap, not a level",
        "No body weight, bioavailability or volume of distribution. Concentration here is dimensionless and relative to a reference dose, not a measured blood level.",
        # Detail level (UserProfile).
        "Detail Level",
        "How much pharmacology is shown by default on substance pages and in the Tolerance tool.",
        "Plain names, pharmacology folded away until you open it.",
        "Mechanism and pharmacokinetics open on the page, receptor names in the Tolerance tool.",
        # Check-in times (CheckInOfferBanner, CheckInScheduleEditor).
        "Use the suggested times",
        "Reset to the suggested times",
        "Adjust these times",
        # Insights cards.
        "Modeled Levels",
        "scheduled",
        # Skins store (SkinWardrobe, OnboardingSkinsStep).
        "substance.wiki",
        "Black, paper and signal cyan, from the effects index",
        "In partnership with substance.wiki ↗",
        "Skins",
        "Make it yours",
        "Skins pay for Piru's development. The journal, the library, and every tool are free.",
        "Free",
        "Paid",
        "Wearing This Skin",
        "Use This Skin",
        "Unlock %@ · %@",
        "Everything, Forever",
        "Every skin there is and every skin still to come.",
        "Restore Purchases",
        "Waiting for Approval",
        "Nothing to Restore",
        "Purchase Not Completed",
        "The skin unlocks as soon as the purchase is approved.",
        "This Apple Account has no Piru purchases.",
        "Nothing was charged. You can try again.",
        "Open App Store",
        "Stay on TestFlight",
        "Your TestFlight skins stayed behind",
        "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store, so Piru is back to its own look for now. Get %@ here and it comes back on its own.",
        "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store. Get %@ here and it's yours for good.",
        "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store. Get them here and they're yours for good.",
        "See Skins",
        "On the App Store",
        "Get on the App Store",
        "Paid skins are in the App Store version. You can still try any of them on here.",
        "Paid skins are only in the App Store version now. Skins you buy or redeem there are yours for good.",
        "Skins are on the App Store now",
        "TestFlight builds don't have paid skins anymore, so Piru is back to its own look here. The App Store version has every skin, and your journal comes with you when you switch.",
        "TestFlight builds don't have paid skins anymore. The App Store version has every skin, and your journal comes with you when you switch.",
        "Redeem a Code",
        # What CYP2D6 does to a substance (CYP2D6NoteSection).
        # Isomer picker racemic-parent label.
        "Regular",
        # QuickLog "Form" pill accessibility label.
        "Formulation",
        # QuickLog brand picker.
        "Extended-release",
        "More…",
        # Usage insights: common-dose ranking + trends metric.
        "Ranked by how often, or by total common-dose units",
        "Common doses",
        "Entries/wk",
        "Common doses/wk",
        "No common dose defined for these substances",
        "No common dose defined",
        "%@ common-dose units across %lld entries",
        "Common doses per week, 7-day rolling average",
        "Common doses per week, 4-week rolling average",
        "Entries/day",
        "Common doses/day",
        "Common doses per day",
        "Which weekdays you log on most",
        "Common-dose units by weekday, most on %@",
        "Which days and hours, by common-dose units",
        "%@ common-dose units",
        "%@ common-dose units, busiest around %@",
        "%@ rising to %@ per day",
        "%@ falling to %@ per day",
        "%@ steady at %@ per day",
        # Configurable dose-time presets (Settings › Journal › Quick Times).
        "Add Preset",
        "Quick Times",
        "Reset to Defaults",
        "That preset already exists.",
        "Choose at least one minute.",
        "Adds “%@”.",
        "Minutes",
        # Benzo effect ladder + occupancy / withdrawal.
        "Faded",
        "Unchanged",
        "strong evidence",
        "moderate evidence",
        "low evidence",
        "%lld%% left",
        "%lld percent left",
        "%lld days",
        "Muscle relaxation",
        "Coordination",
        "Fades near-completely in ~2 weeks",
        "The sleep effect tolerizes",
        "No decline detected",
        "Fades slowly and partially, over months",
        "Develops; rate not quantified",
        "No tolerance detected",
        "About %lld%% of your recent peak GABA-A load right now, summed across everything active.",
        "Combined load across your active GABAergics, relative to your recent peak.",
        "Combined load across your active GABAergics, relative to your recent peak. Alcohol is included; it loads the receptor at a different site.",
        "GABA-A receptor load over time",
        "Combined load relative to your recent peak, currently about %lld percent, clearing over the following days.",
        'Three things people call "withdrawal" that behave differently, and roughly when each starts for drugs like the ones you\'ve logged.',
        "A model of your dose log, not medical advice. Stopping a benzodiazepine abruptly after regular use can cause seizures.",
        "under a day",
        "Your modeled GABA-A load is still about %lld%% of your recent peak — the drug is still clearing, so withdrawal hasn't started yet.",
        "Your modeled GABA-A load is still about %lld%% of your recent peak — the drug is still clearing, so withdrawal hasn't started. On your current clearance it drops into the onset range in about %@.",
        "Research findings, not medical advice. Benzodiazepine discontinuation can be medically dangerous.",
        "Effect-selective tolerance",
        "Some effects fade, others don't",
        "For most drugs every effect tolerizes together. Benzodiazepines are the exception: sedation fades almost completely in about two weeks, while the anxiety relief, memory impairment and loss of coordination barely change. That's why the benzodiazepine card shows an effect ladder instead of one bar.",
        "Why: the receptor comes in subtypes",
        "GABA-A is built from several α-subtypes that adapt at different rates. α1 carries sedation and desensitizes (it uncouples, then the receptors are pulled from the synapse); α5 is required for that sedative tolerance to develop at all; α2 and α3, which carry the anxiety relief, don't adapt. So the dose that no longer makes you sleepy impairs your memory and coordination exactly as much as it did on day one, which is how tolerance quietly drives the dose up.",
        "Benzodiazepine effect kinetics: Vinkers & Olivier 2012; Piot & Jovanovic 2026. These are directions from the literature, graded low — not fitted numbers.",
        "Why these effects differ",
        "Prediction",
        "Prediction from a model",
        # Steady State tool.
        "Values are body content in the dose's units, not a plasma concentration. Real accumulation varies with metabolism, dosing gaps, and metabolites.",
        "Uses the same one-compartment oral model, assuming a regular schedule and linear kinetics. Values are body content in the dose's units, not a plasma concentration. Real accumulation varies with metabolism, dosing gaps, and active metabolites.",
        "Steady State",
        "Where a repeated dose settles, and when",
        "Where a med taken every day settles",
        "Dose each time",
        "Taken every",
        "Every 4 hours",
        "Every 6 hours",
        "Every 8 hours",
        "Every 12 hours",
        "Once daily",
        "Twice daily",
        "Barely accumulates",
        "Accumulates modestly",
        "Accumulates substantially",
        "Each dose has mostly cleared before the next, so the level tracks a single dose.",
        "The level settles around %@ a single dose, reaching steady state in about %@.",
        "Doses stack faster than they clear — the level climbs to roughly %@ a single dose and takes about %@ to get there.",
        "Level over time — climbing to plateau",
        "Estimated amount in your body, in %@. The shaded band is the steady-state range once the level stops climbing; the dashed line is a single dose.",
        "At steady state",
        "Steady state by",
        "fully settled in %@",
        "Accumulation",
        "at the peak, vs. one dose",
        "Plateau range",
        "%@ · trough to peak",
        "Fluctuation",
        "smooth",
        "moderate swing",
        "spiky",
        "Time to steady state depends only on the half-life — not the dose or how often you take it. A bigger dose or shorter gap raises the plateau; it doesn't arrive sooner.",
        "This projects a perfectly regular schedule onto the same one-compartment oral model the Half-Life Calculator uses, assuming dose-proportional (linear) kinetics. Amounts are body content in the dose's units — not a plasma concentration, which would need an individual volume of distribution. Real accumulation varies with metabolism, missed or extra doses, active metabolites, and saturable elimination. A model of the pharmacology, not a dosing plan — it says what a level does, never what a dose should be. Not medical advice.",
        "%@ peak",
        "%@ trough",
        "Climbs from one dose to a steady-state range of %@ to %@ %@, reached in about %lld days",
        "Taking this daily? See where the level settles",
        "Where a med taken on a schedule settles",
        "Half-life data not available for %@.",
        # Bupropion enzyme modulator
        "Bupropion",
        "Bupropion's reductive metabolites strongly inhibit CYP2D6, raising the levels of drugs cleared by it. For prodrugs activated by CYP2D6 (tramadol, codeine), it blocks the activation pathway instead.",
        # Metabolizer variation chart
        "Fast metabolizer",
        "Slow metabolizer",
        "Genetic variation in %@ formation",
        "Same dose, different conversion. The effect varies by genotype.",
        # Insight group previews
        "substance modeled",
        "substances modeled",
        "Add regular meds to project steady state",
        "regular med",
        "regular meds",
        # Receptor load zoom
        "Wide",
        "Medium",
        "Close",
        "Zoom",
        # import file errors
        "The file is empty. Nothing was saved into it, so export again and wait for the save to finish before importing.",
        "This file isn't a Piru export or a PsychonautWiki journal.",
        "This is an encrypted Piru backup. Import it from Tools → Data & Backup, which asks for its passphrase.",
        "Import…",
        "Already keep a journal? Import a Piru backup, encrypted or not, or a PsyLog or DrugsPRO export. Or start with a clean slate.",
        "This backup is encrypted. Enter the passphrase it was made with.",
        "Unlock",
        "Encrypted backup",
        "Pick the .piruenc file and enter its passphrase.",
        "Stock that counts itself",
        "Add what you have on hand, or scan the box. Every dose you log comes off it, with days left and a heads-up before you run out.",
        "Dose logged · 1 tab taken off",
        "%lld tabs · about %lld days left",
        "A Piru, PsychonautWiki, or DrugsPRO file, or an encrypted backup",
        "This file uses export format %lld, which this version of Piru can't read yet. Update Piru, then import it.",
        "%@ The file was written by %@.",
        # Inventory entry by strength, due times, timeline lanes, grapefruit and ALDH2 settings
        "Open Injection Levels",
        "Entry",
        "Count × strength",
        "Added at this strength, in the item's unit.",
        "Counted in %@. A dose logged in mg is taken off at this strength.",
        "Due at %@",
        "Your Body",
        "Splits a busy session's overlapping curves into one lane per substance.",
        "How many substances a session needs before it splits into lanes.",
        "Adds a per-dose grapefruit toggle for substances whose breakdown grapefruit slows (CYP3A4), so the entry records it.",
        "Shows acetaldehyde buildup on alcohol entries. The ALDH2 variant slows its clearance, causing flushing.",
        "This half-life is out of range: projections take 1 minute to 10 years.",
        "This interval is out of range: projections take 1 minute to 1 year.",
        "This schedule takes more than %@ doses to settle, so it can't be projected.",
        "Unstages this group’s meds",
        "Send to dose.wiki",
        "Send to dose.wiki?",
        "Open",
        "This opens dose.wiki's trip report form with this session filled in. Nothing is sent until you submit it there.",
        "Some long notes were shortened or left out to fit.",
        "Discord",
        "Get help with the app or send your suggestions on our Discord server.",
        "Piru %@ is available",
        "It is on GitHub, where Piru comes from, and installing it over this version keeps your journal.",
        "Download",
        "Check for Updates",
        "Once a day, Piru asks GitHub for the newest release. Nothing about you or your journal is sent.",
        "Matches “%@”",
        "Shortcuts",
        "Nothing Open",
        "Choose something from the list to see it here.",
        "%lld entries, busiest on %@, %@ on average",
        "Unavailable",
        "· %@ units",
        "ethanol · ≈ %@ units",
        "≈ %@ units of alcohol",
        "Pin %@",
        "Unpin %@",
        "Pin for Quick Access",
        "Unpin",
        "Adds to interaction check",
        "Removes from interaction check",
        "Muted Interaction Warnings",
        "No Muted Warnings",
        "Pairs you silence from a My Meds interaction warning appear here so you can turn them back on.",
        "Muted pairs are skipped in My Meds interaction warnings. Tools ▸ Interactions always shows every known interaction.",
        "Muted pairs only hide My Meds warnings. You can still inspect them in Interactions or unmute them in Settings.",
        "Don't warn again for this pair",
        "Won't warn again for this pair",
        "Don't warn again for %@ and %@",
        "Muted warnings for %@ and %@",
        "Unmute",
        "Unmute All",
        "Diluent volume",
        "Drug Checking",
        "Drug Checking: %@",
        "Independent testing services can identify what is in a sample. Check each service's site for current hours and submission rules.",
        "No local testing service is listed for your region. These directories and mail-in labs cover other regions.",
        "Free, anonymous postal sample testing across the UK (Public Health Wales)",
        "UK charity running event and city-center drug checking and alerts",
        "Public-health lab analysis by mail via partner programs and public sample results",
        "Reagent test kits, fentanyl strips, and testing guides across the US",
        "Free community FTIR testing in Vancouver and by mail across Canada",
        "Free, confidential walk-in drug checking in Canberra (ACT)",
        "Free, confidential fixed-site (Melbourne) and festival testing in Victoria",
        "Free, publicly funded clinics and event drug checking across New Zealand",
        "Confidential substance analysis service across Spain",
        "Free, anonymous lab testing in Vienna (drop-off centers, pharmacies, and events)",
        "Free, anonymous drug checking in Zurich and mobile services across Switzerland",
        "Anonymous national lab testing network across the Netherlands",
        "Free, anonymous national drug-checking network across France",
        "Free, anonymous substance testing and counseling in Berlin",
        "Anonymous drug checking (TRIP) and drop-in support in Brussels",
        "Drug checking and event support in Portugal",
        "Directory of European drug-checking services and alerts",
        "International mail-in lab sample analysis (paid service)",
        "Search Settings",
        "Skins & Appearance",
        "Community",
        "App display language and widgets",
        "Pharmacology depth on substance pages and Tolerance",
        "Switch between Full catalog and Medical mode",
        "Show substances by their English names",
        "Theme, light or dark mode, skins, and decorations",
        "People added from their own devices and shared sessions",
        "Local profiles and people sharing journals",
        "Reminders, follow-ups, phase alerts, Live Activity, and quiet hours",
        "Unmute recurring My Meds interaction warning pairs",
        "Day start hour, entry times, timeline curves, hidden classes, and adherence",
        "App Lock, passcode, biometrics, Decoy Journal, and hidden details",
        "iCloud backup, sync, export, import, saved copies, and delete data",
        "Reorder, hide, add, or rename tabs in the tab bar",
        "Body weight, Apple Health, heart data, grapefruit, and alcohol flush",
        "Rank substance data sources and browse the bundled database",
        "Discord, GitHub, and feedback links",
        "Disclaimer, data sources, open-source licenses, and privacy",
        "Topical",
        "pump",
        "pumps",
        "scoop",
        "scoops",
        "pen",
        "pens",
        "click",
        "clicks",
        "Grams (g)",
        "Milligrams (mg)",
        "Pumps",
        "Drops",
        "Scoops",
        "per g",
        "per mg",
        "per pump",
        "per drop",
        "per scoop",
        "Amount per g",
        "Amount per mg",
        "Amount per pump",
        "Amount per drop",
        "Amount per scoop",
        "%lld pump",
        "%lld pumps",
        "%lld drop",
        "%lld drops",
        "%lld scoop",
        "%lld scoops",
        "Each component's amount is per %@, and logging it asks for the weight you took.",
        "Lower amount",
        "Raise amount",
        "%lld pen",
        "%lld pens",
        "Fewer pens",
        "More pens",
        "about weekly",
        "Show more",
        "Bind the α2δ subunit of voltage-gated calcium channels, reducing excitatory transmitter release. Gabapentin and pregabalin do not bind GABA receptors despite their names; phenibut also activates GABA-B.",
        "Piru, PsychonautWiki Journal, PsyLog, CSV, or encrypted backup",
        "Overlays heart rate and blood pressure on session timelines. If blood pressure is missing, enable it in **Settings ▸ Health ▸ Piru**.",
        "For importing into PsychonautWiki Journal",
        "Piru, PsychonautWiki Journal, CSV, or encrypted backup",
        "Anticholinergic: diphenhydramine, datura, scopolamine.",
        "Report bugs, suggest features, or compare notes with other users.",
        "Show English substance names in lists and titles. Search finds both.",
        "Piru on Discord",
        "Hidden entries stay in Search, exports, and Insights. Usage excludes supplements, Quiet Med doses, and classes hidden here.",
        "The model covers 63 CNS substances across stimulants, entactogens, opioids, benzodiazepines, gabapentinoids, GHB, dissociatives, psychedelics, SSRIs, and cardiovascular or sleep adjuncts, with manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Focalin XR, Mydayis, Jornay PM, Wellbutrin XL), 8-channel causal tolerance replay, and optional on-device calibration from your prior check-ins and Apple Health heart rate and sleep.",
        "Adjusted from Apple Health heart rate.",
        "Used for Sleep Horizon and bedtime caffeine.",
        "Usual wake time",
        "Calibrated from Apple Health heart rate and sleep",
        "Calibrated from Apple Health heart rate",
        "Shows your body weight, heart rate, blood pressure, workouts, and sleep from Health alongside your journal. Change what Piru can see in the Health app's settings.",
        "Calibrated from check-ins, Apple Health heart rate, and sleep",
        "Use defaults (%@ / %@)",
        "Calibrated from Apple Health sleep",
        "Calibrated from check-ins and Apple Health heart rate",
        "Calibrated from check-ins and Apple Health sleep",
        "Adjusted from prior check-ins and Apple Health heart rate.",
        "Adjusted from Apple Health sleep.",
        "Adjusted from prior check-ins and Apple Health sleep.",
        "Adjusted from Apple Health heart rate and sleep.",
        "Estimated from Apple Health sleep history. Used for Sleep Horizon and bedtime caffeine.",
        "Adjusted from prior check-ins, Apple Health heart rate, and sleep.",
    }

    NEW_KEYS.update(
        {
            "Piru Pro",
            "Pro",
            "Founder",
            "Piru Pro is unlocked in this build.",
            "Piru Pro is active.",
            "Manage Subscription",
            "Rolling 7-day Mood, Focus, and Body curves with causal multi-day carryover.",
            "Annual",
            "Continue free",
            "Subscriptions renew automatically unless canceled at least 24 hours before the end of the current period.",
            "Your purchase unlocks as soon as it is approved.",
            "%lldd gift left",
            "14-day free trial",
            "Upgrade",
            "Everything you used in Piru stays free.",
            "Your exclusive Founder app icon is also unlocked permanently on iOS.",
            "Choose Founder Icon",
            "Sample preview",
            "See 7-day rolling Mood, Focus, and Body carryover calibrated to your check-ins and Apple Health sleep and heart rate.",
            "Unlock with Piru Pro",
            "Single-session curves, multi-day tolerance, and Sleep Horizon remain free.",
            "Personalize with your sleep & heart rate",
            "Create Public Link",
        }
    )

    NEW_KEYS.update(
        {
            "substance.wiki timelines",
            "Study data table",
            "Units unknown",
            "Reported total",
            "Route unknown",
            "Participants: %lld",
            "Study dose (µg base)",
            "After-effects",
            "Study timeline",
            "Reference %lld",
            "Response threshold (% of individual maximum)",
            "This source entry has a recorded timing or route concern.",
            "Participant range",
            "Study statistics describe this condition, not a prediction of your session. The maximum response is a time point, not a peak plateau.",
            "Study article",
            "Read source context",
            "Active duration: onset to offset",
            "Mean ± SD",
            "Partial timing data",
        }
    )

    NEW_KEYS.update(
        {
            "Heart-valve risk with repeated use",
            "Its active metabolite %@ activates the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).",
            "Activates the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).",
            "%@ as a class activate the 5-HT2B receptor, the mechanism behind drug-induced heart-valve damage (valvulopathy).",
            "The documented cases come from chronic or frequent use: fenfluramine, the ergot drugs pergolide and cabergoline, and heavy MDMA use.",
        }
    )
    NEW_KEYS.update(
        {
            "Sertraline and escitalopram showed no added impairment in trials. They did not deepen alcohol's effects on thinking or coordination, though the escitalopram label still advises against drinking.",
            "Added dizziness and drowsiness. Gabapentinoids cause both on their own, and the dronabinol (THC) label warns that drugs causing them add to its effect.",
            "Severe respiratory depression. The sodium oxybate (GHB) label lists sedating anti-epileptic drugs among the depressants that raise its risk of respiratory depression and death, and the pregabalin label warns of the same.",
            "Seizure risk at heavy doses. Pregabalin overdoses have caused seizures, and the amphetamine label warns that stimulants can lower the seizure threshold.",
            "Serotonin syndrome risk. A serotonin-raising drug stacked with a stimulant; the amphetamine label warns about this pairing.",
            "Sudden unconsciousness and slowed breathing. The sodium oxybate (GHB) label warns that general anesthetics and other depressants raise its risk of respiratory depression and death.",
        }
    )
    NEW_KEYS.update(
        {
            "Search scope",
            "Dopamine stores",
            "resting",
            "full",
            "Peaks about %@ after the first dose",
            "Lowest at %@ full, about %@ after the first dose",
            "1 day ago",
            "%lldh %lldm ago",
            "Discard Note",
            "Discard Summary",
            "Add Session Note",
            "Add ${kind} to the latest session",
            "There is no session to add a note to yet.",
            "Note Kind",
            "Counted from your %@ dose",
            "^[%lld combination](inflect: true)",
            "Unlock to Open Your Journal",
        }
    )
    NEW_KEYS.update(
        {
            "Crushed (taken as immediate release)",
            "%@ · crushed",
        }
    )
    NEW_KEYS.update(
        {
            "Change Server…",
            "Encrypted on %@.",
            "Encrypted on Your Server",
            "Enter the server's address, like backup.example.org.",
            "Enter the server's password again to keep backing up.",
            "Password",
            "Restore from Your Server…",
            "Saved each time you leave the app, encrypted on this device first. Turning this off leaves the last backup on the server.",
            "The server has no room for the backup.",
            "The server refused the backup (error %lld).",
            "There's no Piru backup on the server.",
            "This Server Holds a Piru Backup",
            "Turn Off Server Backup",
            "Any WebDAV server works: Nextcloud, a NAS, or [piru-backup](https://github.com/kageroumado/piru-backup), which you can run yourself. Your journal is encrypted before it leaves this device, and the server can't read it.",
        }
    )
    NEW_KEYS.update(
        {
            "Restock Inventory",
            "Adds stock to tracked items without opening Piru, and returns each item's new amount on hand.",
            "Items",
            "Added to each item, in the item's own unit. Leave empty to repeat each item's last refill.",
            "Mark as Full Supply",
            "Restock ${items} by ${amount}",
            "Restock All Inventory",
            "Repeats each tracked item's last refill without opening Piru, and returns each item's new amount on hand.",
            "Restock every tracked item",
            "Restock All",
            "%@: %@ on hand",
            "%@: %@ on hand, still low",
            "Skipped %@: no earlier refill to repeat.",
            "Piru is not tracking any stock yet.",
            "Piru no longer tracks these items.",
            "Enter an amount above zero.",
            "Enter an amount for %@: it has no earlier refill to repeat.",
            "Inventory Item",
            "Amount on Hand",
            "Low on Stock",
            "%@ on hand",
            "%@ on hand, low",
            "Open Screen",
            "Navigation",
            "Screen",
            "Open ${screen}",
            "%lld more",
            "%@ %@ remaining, %lld%% eliminated",
            "One standard drink",
        }
    )
    NEW_KEYS.update(
        {
            "%@ opened your invite. Nothing is shared until you choose what.",
            "Opened your invite",
        }
    )
    NEW_KEYS.add("^[%lld result](inflect: true)")
    NEW_KEYS.add("This device can't read its sync data, so nothing is syncing.")
    NEW_KEYS.add("Bar: participant range; dot: mean.")
    NEW_KEYS.update(
        {
            "Current skin",
            "Every entry is in a class hidden in Settings ▸ Journal.",
            "%@ · active until %@",
            "%@ %@ now",
            "%@ runs past the chart, to ~%@.",
            "%lld%% eliminated in model",
            "%lld%% of %@ %@ left",
            "by %@",
            "Ceiling",
            "Daily dose, in multiples of the lowest one measured: %@ mg gabapentin, %@ mg pregabalin.",
            "Each curve is a percentage of its own peak.",
            "Floor",
            "Near baseline",
            "Near baseline around %@",
            "Near baseline now",
            "Near baseline now with no further doses",
            "No entries match the substance filter in this range.",
            "Nothing above baseline",
            "Now %@ %@",
            "Overlap end",
            "Overlap start",
            "Plateaus around %@, %@× one dose, reached %@; now %@",
            "Reached",
            "Share of the dose absorbed",
            "Showing %lld of %lld",
            "The modeled level from now, fading over the time shown.",
            "Tomorrow",
            "Under %@ in the model now: %@.",
            "With no further doses, near baseline around %@",
            "SkipUI and SkipFuseUI, the parts of Skip that draw Piru's screens on Android. Piru's changes to them are in android/vendor in its repository.",
            "Skip's other modules, which run Piru's Swift code on Android. Piru's changes to them are in android/vendor in its repository.",
            "All Skins",
            "Layout",
            "Grid",
            "Large",
            "List",
            "Skin",
            "Shows today's meds",
        }
    )
    NEW_KEYS.update(
        {
            "Entries recorded per day",
            "substances",
            "per day",
            "Activity · %lld weeks",
            "%lld%% left",
            "before %@",
            "after %@",
            "Help and suggestions",
            "Range: %@ %@",
            "Range: %@ – %@ %@",
            "^[%lld favorite](inflect: true)",
            "^[%lld color](inflect: true)",
            "^[%lld custom substance](inflect: true)",
            "^[%lld custom unit](inflect: true)",
            "Record an Entry",
            "Frequently Used",
            "Browse by Class",
            "Last %lld Days",
            "All Time",
            "Most reported at this dose",
            "As Needed",
            "New Time on %@",
            "After Your Latest Dose",
            "Branded Formulations",
            "By Mechanism",
            "Cross-Tolerance",
            "Display Name",
            "Effect-Selective Tolerance",
            "Heart Data",
            "Model Boundary",
            "PK Columns",
            "Shared With",
            "Shulgin Scale",
            "The Learned Part of Tolerance",
            "Three Timescales",
            "Why This Source",
            "Your Weight",
            "11-OH-THC (Edibles)",
            "All Categories",
            "From Your Last 48 Hours",
            "Handling & Storage",
            "Next in Rotation",
            "Reconstitution Calculator",
            "Reference Table",
            "Heart rate on this graph",
            "Turn On",
            "This device",
            "Full supply",
            "One dose",
            "Known risks for any combination",
            "Backed up to iCloud %@",
            "Storage, exports, and recovery snapshots",
            "Log an injectable estradiol or testosterone ester to see estimated levels.",
            "Log an Injection",
        }
    )
    NEW_KEYS.update(
        {
            "Language",
            "System",
        }
    )
    NEW_KEYS.update(
        {
            "Stock of",
        }
    )
    NEW_KEYS.update(
        {
            "Your Invite",
            "They scan your invite.",
            "person.name",
            "%@'s Meds",
            "%@ · Apple Health",
            "New devices join another journal",
            "Devices on your Apple Account are added automatically to a journal kept on another of your devices. To add one to this journal, use Connect with a Code.",
            "%@ typed the code.",
            "Waiting for %@ to confirm…",
        }
    )
    NEW_KEYS.update(
        {
            "Choose sessions to export",
            "No sessions yet",
            "Nothing to rate yet",
            "Keep rating %@",
            "Rate 1 more day of %@",
            "Rate %lld more days of %@",
            'Medications and stimulants ask "Did it work?" in a session check-in.',
            "A comparison needs %lld rated days on each side, by time, amount, weekday or caffeine.",
            'Answer "Did it work?" in a session check-in, once a day.',
            "Rate Your Latest Session",
            "Your own days, with no control group. A difference is not a cause.",
            "The Diary is one page a day: a few questions from 1 to 5 and a note. Fill in a few days to compare them here.",
            "Open Diary",
            "Coffee",
            "Tea",
            "Every substance, by class",
            "Timeline Settings…",
            "Display",
            "Hour Axis",
            "Places doses along the hours. When off, they stack as a list.",
            "One line per dose, without the route.",
            "Shortens long stretches with no doses.",
            "How much room an hour takes.",
            "Small",
            "Larger",
            "Largest",
            "Curves Show",
            "The shape beside each dose: how strongly it is felt, or how much is still in your body.",
            "Effect",
            "Amount in Body",
            "Full Width Means",
            "A heavy dose of that substance, or the largest dose of it you logged in a period.",
            "Heavy Dose",
            "Zoom, curves, hour axis, compact entries, and hidden substances",
            "Day start hour, entry times, hidden classes, and adherence",
        }
    )
    NEW_KEYS.update(
        {
            "Logged entries",
            "Modeling effects…",
            "Estimated sleep onset vs. usual bedtime (hours)",
            "≥%@ h",
        }
    )
    NEW_KEYS.update({"h", "modeled at %@"})
    NEW_KEYS.update({"%@ min"})
    NEW_KEYS.update({"with %@ %@ · %@ ago", "with %@ · %@ ago"})
    NEW_KEYS.update(
        {
            "Log Dose",
            "Start Dose Log",
            "Saves a dose to the journal without opening Piru.",
            "What was eaten before an oral dose.",
            "Log ${amount} ${unit} of ${substance}",
            "Start a dose log for ${substance}",
            "Logged %@.",
            "The journal could not be opened.",
            "Custom substance",
        }
    )
    NEW_KEYS.update(
        {
            "Published timing",
            "Anecdotal timing",
            "Extrapolated, not validated",
            "Plasma model (illustrative)",
            "Reference timing chart for one administration. Inferred or unknown phases are not used to predict your session.",
            "Modeled drug level in plasma, which is not the same as felt effects. It is not used to predict your session.",
            "Confidence",
            "Low to moderate",
            "Very low",
            "Analyte",
            "Model time to peak level",
            "Model half-life",
            "seconds",
            "Time since administration",
            "Endpoint: modeled “any drug effect” rating on a visual analog scale",
        }
    )
    # Every-N-days schedule.
    NEW_KEYS.update(
        {
            "Custom interval",
            "Every %lld days",
        }
    )
    # Help screen crisis lines, verified against operators.
    NEW_KEYS.update(
        {
            "1737 Need to Talk?",
            "Acil Yardım",
            "Centre Antipoison de Paris",
            "Centre de Prévention du Suicide",
            "Centro de Informação Antivenenos",
            "Emergências",
            "Giftinformationscentralen",
            "Giftlinjen",
            "Giftnotruf Berlin",
            "Hätänumero",
            "Información Toxicológica",
            "Kids Help Phone",
            "Linka první psychické pomoci",
            "Línea 024",
            "Línea 113 Salud",
            "Línea Vida",
            "Línea de Emergencias",
            "Línea de Salud Mental",
            "Línea de la Vida",
            "MIELI Kriisipuhelin",
            "Medisinsk nødnummer",
            "Mind Självmordslinjen",
            "Myrkytystietokeskus",
            "NCMH Crisis Hotline",
            "Nödnummer",
            "Nødnummer",
            "Pieta",
            "Prévention du suicide",
            "SOS Amitié",
            "Samaritan Befrienders Hong Kong",
            "Sanitätsnotruf",
            "Tele-MANAS",
            "Teléfono de la Esperanza",
            "Toxikologické informační středisko",
            "Tísňová linka",
            "Ulusal Zehir Danışma Merkezi",
            "Vergiftungsinformationszentrale",
            "Zelfmoordlijn 1813",
            "Κέντρο Δηλητηριάσεων",
            "Mental Health Hotline",
        }
    )
    # Effect glossary under Tools ▸ Education.
    NEW_KEYS.update({"Effect Glossary", "What each effect means, grouped by kind"})
    # Injection-site rotation.
    NEW_KEYS.update(
        {
            "Left abdomen",
            "Right abdomen",
            "Left thigh",
            "Right thigh",
            "Left glute",
            "Right glute",
            "Left hip (ventrogluteal)",
            "Right hip (ventrogluteal)",
            "Left arm",
            "Right arm",
            "Site",
            "No Site",
            "Injection site",
            "Injection Site",
            "Injection site: %@",
            "Time to log %@: %@. Next: %@.",
        }
    )
    # Check-ins on every session.
    NEW_KEYS.update(
        {
            "Check In on Every Session",
        }
    )
    # Combination products.
    NEW_KEYS.update(
        {
            "Combination",
            "Components",
            "Component",
            "Add Component",
            "Amount per %@",
            "per %@",
            "%@ · per %@",
            "Part of %@",
        }
    )
    # Liquid combination products, logged by volume.
    NEW_KEYS.update(
        {
            "Volume of %@",
            "Part of %@ · %@ mL",
        }
    )
    # Products made in Add a Med: compounded or liquid.
    NEW_KEYS.update(
        {
            "Pills",
            "Tablets",
            "Capsules",
            "%lld pill",
            "%lld pills",
            "%lld tablet",
            "%lld tablets",
            "%lld capsule",
            "%lld capsules",
            "per pill",
            "per tablet",
            "per capsule",
            "per mL",
            "Amount per pill",
            "Amount per tablet",
            "Amount per capsule",
            "Amount per mL",
            "Product",
            "Each component's amount is per mL, and logging it asks for the volume you took.",
            "Each component's amount is per unit.",
            "Choose Substance",
            "%@ solution",
            "Checked off by logging this product.",
            "Edit Product",
            "Name Taken",
            "Single compound",
            "Compounded",
            "Solid",
            "Your Products",
            "Adds it to My Meds",
        }
    )
    # A single-figure phase duration reads as approximate.
    NEW_KEYS.update(
        {
            "%@ – %@ hours",
            "%lld – %lld minutes",
            "≈%@ hours",
            "≈%lld minutes",
            "Reference onset for this route: about %lld minutes.",
        }
    )
    # Spreadsheet (CSV/TSV) import and export.
    NEW_KEYS.update(
        {
            "Not Imported",
            "Latitude",
            "Longitude",
            "Approximate",
            "Day/Month/Year",
            "Month/Day/Year",
            "Recognized",
            "Likely",
            "Guessed",
            "Not in Piru's library, kept as written: %@.",
            "Doses Piru couldn't read are imported as unknown doses, with the text kept in their notes: rows %@.",
            "Rows with no time of day are placed at noon: rows %@.",
            "Row %lld: no substance",
            "Row %lld: no date",
            "Row %lld: “%@” isn't a date Piru can read",
            "The latitude column has values past 90°, which only a longitude can have.",
            "%@ and %lld more",
            "Dose as written: %@",
            "Route as written: %@",
            "Column %@",
            "This file is too large to import. Split it into smaller files and import each one.",
            "This file isn't text Piru can read. Export the sheet as CSV and try again.",
            "This file has no columns Piru can read. Export the sheet as CSV, with one dose per row.",
            "Import a Spreadsheet",
            "Columns",
            "Preview",
            "Imported",
            "Back",
            "Import",
            "Choose File…",
            "A sheet with several tabs exports one file per tab. Import each one; doses already in your journal are skipped.",
            "Doses imported",
            "Already in your journal",
            "Imported doses are grouped into sessions in your journal.",
            "Import Another File",
            "Piru guessed what each column holds. Change any that are wrong.",
            "Choose a Date column and a Substance column to continue.",
            "Field",
            "Date Order",
            "Swap Latitude and Longitude",
            "Decimal Mark",
            "Comma (1,5)",
            "Point (1.5)",
            "“%@” could be a decimal or a number in thousands. Choose the decimal mark this file uses.",
            "Doses to import",
            "Rows read",
            "Nothing is saved until you tap Import.",
            "First Doses",
            "And %lld more.",
            "Map location",
            "Spreadsheet (CSV)",
            "One row per dose, for Excel, Numbers or Google Sheets. Imports back into Piru",
        }
    )
    # Profiles: logging for someone else
    NEW_KEYS.update(
        {
            "For",
            "Goes into %@'s journal",
            "Log For",
            "Log for: %@",
            "Log for",
            "Put each person's doses in",
            "This file has doses for one person",
            "This file has doses for %lld people",
            "^[%lld experience](inflect: true)",
            "Unnamed",
            "You",
            "Put %@'s doses in",
            "This Profile",
            "Everyone",
            "Restore Profiles",
            "Here: %@",
            "From another device",
            "Keep This Device's",
            "Use the Backup's",
            "Into Your Journal",
            "Into Your Journal as %@",
            "As a New Profile",
        }
    )
    # Profiles: shared sessions
    NEW_KEYS.update(
        {
            "With %@",
            "%lld others",
            "Shared with %@",
            "Shows %@'s session",
            "%@'s Session",
            "Open %@'s Journal",
            "Unlink %@'s Session",
            "Every dose stays in both journals. This session stops showing %@ beside yours.",
            "Couldn't Remove",
            "Add People…",
            "Add People",
            "Links the session each person logged around the same time.",
            "%@ has no session around this time.",
            "In this session",
            "Couldn't Add",
        }
    )
    # Profiles across devices
    NEW_KEYS.update(
        {
            "This session has no doses to share.",
            "Choose someone to share with.",
            "This share was sent to someone else.",
            "This share is damaged or was changed after it was sent.",
            "This share came from one of your own journals.",
            "Scan from Photo",
            "Check Code",
            "This is from a different phone. Add it only if you know who sent it.",
            "The check code shows here once %@ sends you a session.",
            "Pair",
            "Scanner Unavailable",
            "Share With",
            "Share With…",
            "Piru Session",
            "Send",
            "Paired %@",
            "People",
            "Unpair %@?",
            "Couldn't Open",
            "Nothing Here",
            "Pair with %@?",
            "Paired",
            "%@ shared a session",
            "Add to Your Journal",
            "Shows beside your session from the same time. Their doses stay out of your own curves and stats.",
            "Shared Session",
            "Added %@'s session",
            "It shows beside your session from the same time.",
            "Open Session",
        }
    )
    NEW_KEYS.update(
        {
            "Your name",
            "Save Name",
            "Your Name",
        }
    )
    NEW_KEYS.update({})
    # Profiles: shared stock and your name
    NEW_KEYS.update(
        {
            "Shared",
            "%@'s",
            "Shared with you",
            "Shared by %@",
            "Shared with %@",
            "Your Name",
            "Other profiles show you by this name.",
            "View Options",
        }
    )
    # Profile photos
    NEW_KEYS.update(
        {
            "Photo",
            "Choose Photo",
            "Choose Another Photo",
            "Couldn't Use This Photo",
            "Move and Scale",
            "Choose",
            "Drag to move it, pinch to scale it.",
        }
    )
    # Metabolic-modulation strength
    NEW_KEYS.update({"Weak effect", "Moderate effect", "Strong effect"})
    # Receptor load zoom: its own key, so the Close buttons are not translated "near"
    NEW_KEYS.add("Close-up")
    # Windows, the schedule picker, and the enantiomer bars
    NEW_KEYS.update(
        {"Last %lld days", "All time", "Repeats", "S-enantiomer", "R-enantiomer", "racemate"}
    )
    # The ± on an estimated dose.
    NEW_KEYS.update({"Might be off by", "%@ %@, give or take %@", "give or take %@ %@"})
    # App Lock and Privacy
    NEW_KEYS.update(
        {
            "App Lock",
            "Lock Piru",
            "Face ID",
            "Touch ID",
            "Optic ID",
            "Fingerprint or Face",
            "Change Passcode",
            "Lock After",
            "Immediately",
            "1 Minute",
            "15 Minutes",
            "Lock Now",
            "Outside Piru",
            "Hide Details",
            "Blur in App Switcher",
            "Enter Piru Passcode",
            "Use Face ID",
            "Use Touch ID",
            "Use Optic ID",
            "Use Fingerprint or Face",
            "Try again at %@",
            "Passcode",
            "%lld of %lld digits entered",
            "Open Piru",
            "Enter Your Passcode",
            "Create a Decoy Passcode",
            "Enter a New Passcode",
            "Create a Piru Passcode",
            "Enter It Again",
            "Those didn't match. Start again.",
            "Couldn't save the passcode. Try again.",
            "Reminder",
            "Privacy",
            "Delete",
        }
    )
    # Device backups
    NEW_KEYS.update(
        {
            "Files",
            "Protect with a Passphrase Instead",
            "Use iCloud Keychain Instead",
            "Enter Passphrase",
            "Couldn't Change the Backup Key",
            "Waiting for iCloud Keychain",
            "Restore Your Journal",
            "Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.",
            "Restore",
            "Passphrase",
        }
    )
    # Decoy Journal
    NEW_KEYS.update(
        {
            "Decoy Journal",
            "On",
            "Off",
            "Needs App Lock",
            "A second journal of coffee and vitamins that opens in place of yours.",
            "Everyday",
            "Coffee and vitamins, most days",
            "Shows",
            "Decoy Passcode",
            "At the lock screen",
            "Back Tap",
            "Set up in Shortcuts",
            "Every Launch",
            "Until you enter your passcode",
            "Open It With",
            "For Back Tap, make a shortcut with Piru's Switch Journal action, then pick it in Settings ▸ Accessibility ▸ Touch ▸ Back Tap.",
            "Turn Off Decoy Journal?",
            "Delete Decoy Journal",
            "Turning it off deletes the decoy journal and everything logged in it.",
            "Couldn't Change Decoy Journal",
            "Switch Journal",
            "Switches the journal Piru shows.",
        }
    )
    # Seal When iPhone Locks
    NEW_KEYS.update({})
    # Backup to a folder and the Back Up Piru shortcut
    NEW_KEYS.update(
        {
            "Piru can't make a backup right now.",
            "This Folder Holds a Piru Backup",
            "Merge It, Then Back Up Here",
            "Replace It",
            "Back Up Piru",
            "Unlock your iPhone to back up Piru.",
            "On My iPhone",
            "On My iPad",
        }
    )
    # What device backups carry: the journal, the encrypted backup, or nothing
    NEW_KEYS.update(
        {
            "Nothing",
            "Settings Only",
        }
    )
    # Device backups: opt-in, the backup key by hand
    NEW_KEYS.update(
        {
            "Backup Key",
            "Show Backup Key",
            "Enter a Backup Key",
            "Enter the Backup Key",
            "Use Key",
            "Keep it where you keep passwords. Anyone who has it can open your Piru backups.",
            "That isn't a Piru backup key. A key is 64 characters: digits and the letters A to F.",
            "That key doesn't open this backup.",
        }
    )
    # Device backups: the key section's notes
    NEW_KEYS.update(
        {
            "Your passphrase opens Piru's encrypted backups. Without it, they can't be opened.",
        }
    )
    # Decoy Journal: the sensor the device has
    NEW_KEYS.update(
        {
            "Your passcode at the lock screen brings your journal back.",
            "Face ID opens whichever journal is showing.",
            "Touch ID opens whichever journal is showing.",
            "Optic ID opens whichever journal is showing.",
            "Your fingerprint or face opens whichever journal is showing.",
        }
    )
    # App Lock: the pad's short biometric label
    NEW_KEYS.update(
        {
            "Biometrics",
        }
    )
    NEW_KEYS.update({"Receptor Search", "Substances by target and binding strength"})
    # About ▸ Privacy: the iCloud Backup row
    NEW_KEYS.update(
        {
            "Off until you turn it on. Your journal is encrypted on this device before it's uploaded. The key stays in your iCloud Keychain or comes from your passphrase, so neither Apple nor Piru can read it."
        }
    )
    NEW_KEYS.update(
        {
            "Previous step",
            "Next step",
            "Pause",
            "Play the explanation · %@",
            "Replay",
            "Play",
            "Step",
            "what your brain is used to",
            "the gap",
            "Assumptions and limits",
        }
    )
    NEW_KEYS.update(
        {
            "GitHub",
            "Source code and contributions",
            "On X",
            "Rate Piru",
            "tab",
            "tabs",
            "cap",
            "caps",
            "drop",
            "drops",
            "units",
        }
    )
    NEW_KEYS.update(
        {
            "Support Piru",
            "Ko-fi, Throne, Monero or Bitcoin",
            "Piru is free, with no ads and no account. If it's useful to you, you can help keep it going.",
        }
    )
    # Sync: the onboarding step, Settings ▸ Data and How Encryption Works
    NEW_KEYS.update(
        {
            "Sync",
        }
    )
    # Sync: joining a device and the device list
    NEW_KEYS.update(
        {
            "Sharing",
            "Your journal is on one other device.",
            "Your journal is on %lld other devices.",
            "Waiting for your other device. Open Piru there.",
            "On %lld devices",
            "Synced %@",
            "Your Devices",
            "Everything",
            "%@ sees",
            "Since",
            "Stop Sharing",
            "Nothing here yet.",
            "%@'s Journal",
            "%@ shares their journal with you",
            "%@ · since %@",
            "Added",
            "%@ wants to share journals instead",
            "Before a Merge",
            "Before a Merge Was Undone",
            "Before an Update",
            "Sharing Ends With",
            "Your Apple Account has another journal",
            "On %@ since %@.",
            "On %@.",
            "Waiting for your answer about the journal on your Apple Account.",
            "Don't Share",
            "No device joins. You each keep your own journal.",
            "Piru couldn't save a copy of this device's journal first, so nothing was merged. Free up storage and try again.",
            "Share with %@",
            "Sharing Instead",
            "Waiting for %@ to accept…",
            "Waiting for %@ to add this device.",
            "Added %@",
            "Paste",
            "Remove %@?",
            "Device Added",
            "Not Added",
            "Nothing was shared with the other device. To add it, start again with a new code.",
            "Expires in %@",
            "They Match",
            "Add %@?",
            "Check that %@ shows these three words.",
            "A code is a number and three words, like 4 orange tiger lemon.",
            "The code expired. Start again with a new code.",
            "The code didn't work. Start again with a new code.",
            "Joined",
            "Code",
            "Join",
            "Scan Code",
        }
    )
    NEW_KEYS.update(
        {
            "That didn't work. Check your connection and try again.",
            "Leave %@'s Journal?",
        }
    )
    NEW_KEYS.update(
        {
            "In parentheses: estimated blood alcohol, based on %@",
            "In parentheses: estimated blood alcohol",
            "Add Your Weight",
            "%@ of %@ %@ remaining, estimated blood alcohol %@",
            "Use the average (%@)",
            "Sleep Horizon",
            "+%@ later",
            "Typical range %@",
            "Wakefulness stays active about %@ after Feeling settles.",
            "Tolerance applied",
            "Curves reflect your recent dose history.",
            "Baseline",
            "Wakefulness",
            "Energy & Focus",
            "Dopamine & Stores",
            "Calibration & Formulations",
            "Feeling tracks the gap between extracellular dopamine and a fast-adapting set-point, weighted by how quickly levels rise, plus releaser serotonin warmth and opioid liking.",
            "Energy follows cortical dopamine and norepinephrine with slower adaptation than Feeling, so therapeutic focus holds across extended-release schedules and declines steadily.",
            "Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and circadian rhythm) against autonomic wakefulness drive. Because wakefulness adapts far less than Feeling, sleep can stay pushed back hours after Feeling settles.",
            "Amphetamine-type releasers move dopamine out of storage vesicles into the cell and push it out through the dopamine transporter running in reverse, while reuptake blockers hold dopamine in the synapse without emptying stores.",
            "Single clinical doses leave vesicular stores mostly full; sustained multi-day heavy dosing draws down a slower synthesis reserve.",
            "The model is calibrated on human clinical curves for amphetamine, lisdexamfetamine, methylphenidate, 3-MMC, 2-MMC, and mephedrone, and incorporates manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Mydayis) plus adaptive tolerance from your logged history.",
            "These curves illustrate model estimates. They do not measure your feelings, focus, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.",
            "An example: one 40 mg dose of amphetamine by mouth at 08:00, as the model estimates it.",
            "You take a dose. Dopamine rises and stays elevated for hours.",
            "Your brain adapts toward that higher level.",
            "Feeling tracks the gap above what your brain has adapted to.",
            "Body wakefulness adapts least of all, staying active about %@ after Feeling settles and setting your Sleep Horizon.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, the second Feeling peak is %@ smaller, and sleep shifts %@ later.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, Feeling rises %@ above the first peak, and sleep shifts %@ later.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, Feeling matches the first peak, and sleep shifts %@ later.",
        }
    )
    NEW_KEYS.update(
        {
            "Import This File?",
            "This file has its own name, doses, duration or half-life for %@. Piru will show those in place of the library's.",
            "This file sets its own source priority. The doses, durations, classes and interactions Piru shows can change with it.",
        }
    )
    NEW_KEYS.update(
        {
            "Check on Friends",
            "Check on %@",
            "Next reminder at %@.",
            "No reminders left for this session.",
        }
    )
    NEW_KEYS.update(
        {
            "Sharing Duration",
            "Until Turned Off",
            "6 Hours",
            "12 Hours",
            "1 Day",
            "3 Days",
            "1 Week",
            "Until %@",
        }
    )
    NEW_KEYS.update(
        {
            "Show Everyone on Graph",
            "Shows or hides their curves on the graph",
        }
    )
    NEW_KEYS.update(
        {
            "Always Together",
            "Every entry, session, and note, and %@'s doses show in your sessions from the same time.",
            "%@'s doses show in your sessions once %@'s journal is shared with you.",
            "Always together",
        }
    )
    NEW_KEYS.update(
        {
            "Is your current session with %@?",
            "Yes",
            "No",
            "What they logged around this time shows on the session's graph.",
        }
    )
    NEW_KEYS.update(
        {
            "With",
            "Who's With You",
            "Ask About Sessions Together",
        }
    )
    # Devices & Backup ▸ Server.
    NEW_KEYS.update(
        {
            "Server",
            "Your Own",
            "Not Set",
            "Address",
            "Checking…",
            "Another Server",
            "Server: %@",
            "This device's server address was lost. Enter it again, or choose Piru.",
            "The server passes your journal between your devices and to the people you share with. Your journal is encrypted before it leaves this device, and no server can read it.",
            "Connected to %@. On your own server, changes arrive when you open Piru. Your other devices need the same server.",
            "The name of a server that runs Piru's relay, like relay.example.org.",
            "To change the server, stop sharing with %@ first. Sharing works between people on the same server.",
            "Use the server's name. Piru can't check the certificate of an IP address.",
            "Enter the server's name, like relay.example.org.",
            "%@ has a certificate this device doesn't trust.",
            "%@ is not a Piru server.",
            "The server at %@ is too old for this version of Piru. Update it, then connect again.",
            "The server at %@ is set up under another address.",
            "The server wasn't changed. Try again.",
            "This code is from a device that uses Piru's server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server.",
            "This code is from a device that uses its own server. To connect the two, choose the same server on both in Settings ▸ Devices & Backup ▸ Server. The other device shows its server under the code.",
            "This invite is from someone who uses another server. Sharing works between people on the same server.",
            "Change the server?",
            "Change Server",
        }
    )
    NEW_KEYS.update(
        {
            "Avg.",
            "Longest break %@",
            "Apple Health, last %@",
            "Hour by weekday",
            "Hours by substance",
            "First and last dose",
            "Substance timeline",
            "Time between",
            "Days in a row",
            "Classes over time",
            "Amounts",
            "Doses in a day",
            "What comes first",
            "Substances in a day",
            "How sessions felt",
            "Heart rate after a dose",
            "With food",
            "Places",
            "Injection sites",
            "Entries, substances and the daily average",
            "Which hours of which weekdays",
            "When a day with a substance starts and ends",
            "When each substance was in use",
            "How often each substance is logged, over time",
            "The longest stretch of consecutive days",
            "How the mix of classes shifts",
            "The amounts actually taken",
            "The most-logged substances and their routes",
            "Which substances share a day",
            "Which of a pair is taken first",
            "How many substances share a day",
            "Doses on an empty stomach or with a meal",
            "Where doses were logged",
            "Which injection sites were used",
            "How often",
            "How much",
            "Logged with",
            "Needs 2 substances with 5 entries each",
            "Needs a substance logged on 5 days",
            "Needs 2 substances and a range of 7 days",
            "Needs a substance logged on 4 days",
            "Needs a substance logged 3 days in a row",
            "Needs entries in 2 classes",
            "Needs a dose of a substance with known dose levels",
            "Needs 5 doses of a substance with an amount",
            "Needs a substance logged twice a day on 3 days",
            "Needs 2 substances logged on the same day",
            "Needs 2 substances logged within 6 hours of each other on 5 days",
            "Needs 7 days with entries",
            "Needs 5 sessions",
            "Needs 6 check-ins rating mood or energy after one substance",
            "Needs Apple Health heart rate around 5 doses of a substance",
            "Needs 5 entries with a tag",
            "Needs 5 entries with a meal state",
            "Needs 5 entries with a place",
            "Needs 5 entries with an injection site",
            "%@ to %@",
            "%@ bpm",
            "Show %lld of %lld",
            "No entries in this class",
            "Busiest: %@",
            "%@ mostly around %@",
            "Around %@",
            "%@, from %@ to %@",
            "Every day",
            "Every %@",
            "%@ · running now",
            "%@ · ended %@",
            "Usually %@",
            "4 in 5 doses were this amount",
            "4 in 5 doses between %@ and %@",
            "1 dose on a typical day",
            "%lld doses on a typical day",
            "Days by number of doses",
            "1 dose",
            "2 doses",
            "3 doses",
            "4 or more",
            "Wait before the next dose",
            "The next one usually %@ later",
            "%@ later · %lld of %lld days",
            "%@, then %@",
            "%@ later, on %lld of %lld days",
            "1 substance on a typical day",
            "%lld substances on a typical day",
            "Most in one day: %lld · %@",
            "sessions",
            "typical length",
            "doses each",
            "Under 1 hour",
            "1 to 3 hours",
            "3 to 6 hours",
            "6 to 12 hours",
            "Over 12 hours",
            "Longest: %@ · %@",
            "%lld check-ins, by hours after the first dose",
            "Sessions by their highest Shulgin rating",
            "Rating",
            "Series",
            "%@ typical · %lld doses",
            "Edit Sections",
            "Mood highest %@ after the first dose",
            "Energy highest %@ after the first dose",
            "Last logged %@ ago",
            "Half the days start within %@ of it",
        }
    )
    NEW_KEYS.update(
        {
            "Presets",
            "Daily meds",
            "Timing, days in a row, breaks, amounts and food",
            "Combinations, order, length, mood and heart rate",
        }
    )
    NEW_KEYS.update(
        {
            "relativeAmount.form",
            "A little",
            "A bit less",
            "Usual",
            "A bit more",
            "A lot",
            "About %@ %@",
            "Add “%@”",
            "Choose Another File",
            "Importing…",
            "Single",
            "Double",
            "Size",
            "Coffee & Tea",
            "Medication",
            "Hormones",
            "Everything Else",
            "Something Else",
            "Cigarette",
            "Vape",
            "Joint",
            "Hookah",
            "Log %lld",
            "Logged",
            "cigarette",
            "cigarettes",
            "joint",
            "joints",
            "bowl",
            "bowls",
            "hit",
            "hits",
            "puff",
            "puffs",
            "pouch",
            "pouches",
            "vape",
            "hookah",
            "Common in France",
            "Common in the US",
            "DrugsPRO",
            "PsyLog",
            "PsychonautWiki Journal",
            "Piru on Another Device",
            "Every few days",
            "How Often",
            "Remove Time",
            "Export your journal and save the file",
            "Export your journal in DrugsPRO",
            "Save the file",
            "Open Settings in PsyLog",
            "Find a substance",
            "Hide Names in Reminders",
            "Hide Substance Name",
            "Open Piru on your other device",
            "Remind Me %lld Times a Day",
            "Remind Me at %@",
            "Remind Me at %@ and %@",
            "Remind Me on Dose Days",
            "Route: %@",
            "Switches between logged routes for this substance",
            "Set Up %@",
            "Since %@",
            "Still need to log it?",
            "Time for your dose",
            "Weight",
            "Where is your journal?",
            "Which medication?",
            "Which supplement?",
            "^[%lld note](inflect: true)",
            "Log %lld Entries",
            "Log for %@",
            "Choose a Strength",
            "Log 1 entry",
            "Log 1 drink",
            "My Med",
            "Log %lld entries",
            "Log %lld entries for %@",
            # Onboarding unslop pass
            "iCloud Backup Found",
            "Which hormone?",
            "Save Without Reminder",
            "Enter Amount",
            "Piru only sends reminders you set.",
            "Time to log %@.",
            "JSON or CSV File",
            "Open PsychonautWiki Journal, then go to Settings",
            "Tap Export Data and save the file",
            "In Piru, open Settings ▸ Devices & Backup",
            "JSON exports from Piru, PsychonautWiki Journal, PsyLog, or DrugsPRO",
            "CSV or TSV spreadsheets (you'll map columns next)",
            "Choose the saved file below",
            "Choose File",
            "No Entries Found",
            "Journal Imported",
            "Doses",
            "^[%lld unrecognized substance](inflect: true)",
            "Kept as written",
            "End-to-end encrypted",
            "Syncing journal…",
            "Tap here any time to record what you've taken.",
            "Heavy sedation and blackout risk. High doses can suppress breathing and raise aspiration risk.",
            "Heavy sedation and respiratory depression risk. High doses of alcohol and benzodiazepines can suppress breathing and airway reflexes.",
            "Deep sedation and loss of coordination. Heavy doses raise unresponsiveness and aspiration risk.",
            "Compounded sedation and impaired coordination. High doses can slow breathing, especially alongside opioids.",
            "Full",
            "Medical",
            'No approved medicines or supplements match "%@".',
            "Switch to Full Catalog",
            "Switch anytime in Library or Settings.",
        }
    )
    NEW_KEYS.add("Additional source context")
    # Dose-reference strings are not extracted by Xcode on a CLI-only checkout.
    NEW_KEYS.update(
        {
            "substance.wiki dose references",
            "These dose references have been withdrawn. No bands are shown.",
            "These proposed bands are editorial hypotheses. Human observations do not establish population-wide intensity bands or a safe upper limit.",
            "Published units",
            "Population and limits",
            "Excluded from calculations by the source.",
            "All evidence and source context",
            "Provisional human reference · editorial hypotheses",
            "Published dose reference",
            "Confidence: %@",
            "Source explanation",
            "No supporting sources or observations are linked to this band.",
            "Human observation",
            "Reported amount",
            "Population and context",
            "Chemical form",
            "Observed effects",
            "Adverse effects",
            "Source date",
            "Source revision",
            "Source context",
            "Citation",
            "Source location",
            "Source link unavailable",
            "Warnings",
            "Source-supported",
            "Low-confidence reference",
            "Editorial hypothesis",
            "Unverified legacy reference",
            "Status not specified",
            "Not specified",
            "Not reported",
            "Historical self-experiment",
            "Historical summary",
            "Clinical trial",
            "Unverified personal report",
            "Primary source · full text reviewed",
            "Primary source · abstract reviewed",
            "First-person report",
        }
    )
    NEW_KEYS.update(
        {
            "At once",
            "Over time",
            "Pick time range…",
            "Timing",
            "Start now",
            "End now",
            "Starting now",
            "Ending now",
            "Anchor",
            "Add Duration",
            "Add Duration…",
            "Over-Time Durations",
            "Quick duration presets in the “Over time” section of the “Now” menu.",
            "Customize quick offsets and over-time durations in the log time menu.",
            "Consumed over time",
            "Consuming · %@ left",
            "1 day",
            "Next %lld min",
            "Next %lldh",
            "Next %lldh %lldm",
            "Over %lld min",
            "Over %lldh",
            "Over %lldh %lldm",
            "Last %lld min",
            "Last %lldh",
            "Last %lldh %lldm",
            "over %@",
            "Not from stock",
            "Keeps this dose out of your tracked inventory.",
            "Adds to the %@ you already track.",
            "Select Month…",
            "Collapses to week strip",
            "Expands to full month calendar",
            "Previous Week",
            "Next Week",
            "Upcoming",
            "AM/PM",
            "Partial",
            "Missed",
            "Pre-start",
            "Not logged yet",
            "%lld logged",
            "Today · %@",
            "Yesterday · %@",
            "Before your schedule started. Tap a circle to log a dose for this day.",
            "No scheduled meds due on this day.",
            "Open Entry",
            "Options for this logged entry",
            "Undo",
            "%@ · logged at %@",
            "Logged %@ at %@",
            "Logged %lld doses",
            "%lld of %lld scheduled doses in %@",
            "No scheduled doses in %@",
            "Opens yesterday in Adherence",
        }
    )
    # Substance Detail v2 & Nervewing NEW_KEYS
    NEW_KEYS.update(
        {
            "%@ changes these",
            "%@ release",
            "%@ slows",
            "%@ speeds up",
            "%@ stays active (%@ half-life) — drives full washout.",
            "%@ with food",
            "%@ · Reported route",
            "%@ · Typical dose",
            "%lld min read",
            "%lld wk",
            "%lld%% absorbed",
            "%lld%% peak level",
            "%lldm faster peak",
            "+%lld%% absorbed",
            "+%lld%% peak level",
            "+%lldm slower peak",
            "50%% left (%@)",
            "ABSORBED INTO BLOOD",
            "Activates",
            "Active drug cleared",
            "All %lld",
            "All effects",
            "Amplifies",
            "At %@",
            "Blocks",
            "Boosts level",
            "Brand Release Timelines",
            "Changes Drug Levels",
            "Clears slower with repeated doses (self-blocking enzyme kinetics).",
            "Combination / co-use",
            "Common Myths",
            "DOWNSTREAM EFFECTS",
            "Depends on CYP2D6 genetics — varies sharply between people.",
            "Don't mix",
            "Excerpt",
            "Extended tail",
            "Field Reports",
            "First-hand psychoactive bioassays and summaries.",
            "First-person reports",
            "HOW LONG IT STAYS IN YOUR BODY",
            "Half-life %@",
            "Hide lab values",
            "Hide study details",
            "High personal tolerance noted",
            "High tolerance",
            "How It Works",
            "Inactive",
            "Initial kick",
            "Lowers %@ levels",
            "Mix With Care",
            "Modulates",
            "Mostly clear",
            "Negligible",
            "Nervewing · %@ · %lld min read",
            "Norfluoxetine (8.6d half-life) keeps working ~5–6 wk — which is why MAOIs require a 5-week wait after stopping.",
            "Quiets",
            "REPORTED IN POST",
            "Raises %@ levels",
            "Raises their blood levels",
            "Read full report",
            "Read original on Nervewing",
            "Read source report",
            "Reduces active %@",
            "Releases",
            "Report Summary",
            "Reported Effects",
            "Show PK study details",
            "Show all %lld reports",
            "Show full mechanism",
            "Show lab binding values (nM · species)",
            "Single-author estimate (n=1), not validated dosing",
            "Single-author estimate (n=1), not validated dosing · co-use noted in timeline",
            "Slows %@",
            "Slows %@ for %@",
            "Speeds up %@",
            "Speeds up %@ for %@",
            "Tap a brand",
            "These change %@",
            "Tolerance-adjusted author estimate (not naive dosing)",
            "Tolerance-adjusted author estimate (not naive dosing) · co-use noted in timeline",
            "Typical dose",
            "Use with caution",
            "User reports",
            "Usually low risk",
            "WHAT IT TURNS INTO",
            "Wait %lld weeks after stopping",
            "Water & Heat",
            "Weaker or blunted",
            "Works less well",
            "^[%lld target](inflect: true)",
            "bleeding",
            "blunts roll",
            "clears %lld%%",
            "kidney",
            "nervewing.blogspot.com",
            "serotonin",
            "slow CYP2D6",
            "typical CYP2D6",
            "· blood peak %@",
            "base-donnees-publique.medicaments.gouv.fr · Extract %@",
            "French national public medicines database.",
            "Risk of serotonin syndrome and elevated blood pressure. The buspirone label contraindicates combining it with MAOIs (including linezolid and intravenous methylene blue) and requires a 14-day washout.",
            "Serotonin syndrome risk. Buspirone activates 5-HT1A receptors alongside a serotonin-raising drug, and the buspirone label advises monitoring for serotonin syndrome.",
            "Added serotonergic activity. Buspirone is often prescribed with SSRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs.",
            "Added serotonergic activity. Buspirone is often prescribed with SNRIs, and the buspirone label advises monitoring for serotonin syndrome when combined with other serotonergic drugs.",
            "Trials found no added motor or cognitive impairment with alcohol. Individual CNS effects can vary, and the buspirone label still advises avoiding alcohol.",
            "Espresso",
            "Filter Coffee",
            "Latte",
            "Cold Brew",
            "Black Tea",
            "Green Tea",
            "Matcha",
            "Common in Japan",
            "Body",
            "Foggy",
            "Exhausted",
            "Calm",
            "Strained",
            "Wakefulness stays active about %@ after Mood settles.",
            "Modeled respiratory load is elevated across overlapping sedatives or opioids.",
            "Calibrated",
            "Adjusted from %lld prior check-ins.",
            "Focus & Fatigue",
            "Calibration & Personalization",
            "Mood tracks the gap between extracellular dopamine and a two-speed adapting set-point, weighted by how quickly levels rise, plus serotonin warmth, opioid liking, and 5-HT2A or NMDA mood lift.",
            "As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Mood below baseline before recovering overnight; deeper dips shift toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.",
            "Focus follows prefrontal dopamine and norepinephrine inside an inverted-U optimal window: therapeutic doses sustain Clear or Driven focus, while suprathreshold overstimulation scatters focus and sustained cognitive wear or comedown shifts it into Foggy or Exhausted.",
            "Body blends peripheral cardiovascular arousal with lower-threshold central wakefulness on a 0–100% scale (Calm, Active, Elevated, Strained), adjusted for chronic autonomic habituation.",
            "Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and a circadian phase aligned to your habitual wake time) against combined autonomic and central wakefulness, adenosine A2A blockade, sedation, and wakefulness-attenuated melatonin.",
            "The model covers 63 CNS substances across stimulants, entactogens, opioids, benzodiazepines, gabapentinoids, GHB, dissociatives, psychedelics, SSRIs, and cardiovascular or sleep adjuncts, with manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Focalin XR, Mydayis, Jornay PM, Wellbutrin XL), 8-channel causal tolerance replay, and optional on-device calibration from your prior check-ins.",
            "These curves illustrate model estimates. They do not measure your mood, focus, body load, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.",
            "Now %@ (%lld%%); expected to peak %@ (%lld%%) about %@ after the first dose",
            "Now %@ (%lld%%); peaked %@ (%lld%%) about %@ after the first dose",
            "One modeled dose. Mood peaks around hour %lld, while body stimulation delays sleep by about %@.",
            "Mood tracks the gap above what your brain has adapted to.",
            "Effects feel strongest while dopamine is rising. 2 hours after the peak, dopamine is down %@ while Mood is down %@.",
            "Focus adapts more slowly, declining steadily and outlasting Mood.",
            "Body stimulation adapts least of all, staying active about %@ after Mood settles and setting your Sleep Horizon.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, the second Mood peak is %@ smaller, and sleep shifts %@ later.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, Mood rises %@ above the first peak, and sleep shifts %@ later.",
            "The same dose again at hour %lld: dopamine climbs %@ higher, Mood matches the first peak, and sleep shifts %@ later.",
            "7-Day Effects",
            "Rolling Mood, Focus, Body, and Sleep Horizon across the week",
            "Log CNS substances to see 7-day rolling Mood, Focus, Body, and Sleep Horizon estimates.",
            "Nothing Modeled This Week",
            "None of the entries logged over the last 7 days map to a modeled CNS pharmacology profile.",
            "Last 7 Days",
            "Rolling tolerance and carryover",
            "Axis",
            "Daily Summary",
            "Peak states and Sleep Horizon shift",
            "Tolerance %@×",
            "Body %@ (%lld%%)",
            "On time",
            "Calibrated from %lld check-ins",
            "Model estimates illustrate rolling pharmacology from your log. Not medical advice.",
            "DAT %@×",
            "%@ · %lld%%",
            "Distinct rated days",
            "Most rated",
            'Each comparison runs per substance over distinct rated days, grouping by one factor at a time and counting how often you rated the dose "about right" or more. These describe your entries; they don\'t show that a substance, dose, or timing caused a difference.',
            "Not enough distinct rated days for one substance yet. Comparisons run per substance and need at least %lld distinct rated days in each group (%lld total for the same substance). With fewer days, one bad week can skew the results.",
            "%lld / %lld rated days for %@",
            "%lld rated days for %@",
            "Darker",
            "Lighter",
            "Softer",
            "More vivid",
            "Vividness",
            "Darker to lighter",
            "Softer to more vivid",
            "headache",
            "anxiety",
            "sleep",
            "pain",
            "nausea",
            "mood",
            "energy",
            "focus",
            "relax",
            "appetite",
            "auditory",
            "cognitive",
            "emotional",
            "gastrointestinal",
            "gustatory",
            "interoceptive",
            "motor",
            "olfactory",
            "selfhood",
            "sexual",
            "social",
            "somatic",
            "spatial",
            "spiritual",
            "synesthetic",
            "tactile",
            "temporal",
            "vestibular",
            "visual",
            "world-experience",
            "visual distortions",
            "auditory distortions",
            "olfactory change",
            "gustatory change",
            "synesthetic change",
            "vestibular change",
            "body awareness change",
            "body load",
            "motor change",
            "gastrointestinal effects",
            "emotional change",
            "cognitive change",
            "time distortion",
            "spatial change",
            "world-experience change",
            "selfhood change",
            "spiritual experience",
            "social change",
            "tactile change",
            "sexual change",
            "sleep disturbance",
            "amnesia",
            "anxiety relief",
            "awe",
            "blurred vision",
            "bruxism",
            "calmness",
            "complex visual hallucination",
            "confusion",
            "constipation",
            "derealization",
            "difficulty falling asleep",
            "dizziness",
            "drowsiness",
            "dry mouth",
            "dysphoria",
            "ego dissolution",
            "emotional warmth",
            "empathy enhancement",
            "euphoria",
            "geometric imagery",
            "impaired balance",
            "incoordination",
            "increased appetite",
            "increased focus",
            "irritability",
            "itching",
            "jaw tension",
            "loss of appetite",
            "memory impairment",
            "motivation enhancement",
            "muscle relaxation",
            "muscle tension",
            "nystagmus",
            "pain relief",
            "palpitations",
            "paranoia",
            "physical comfort",
            "restlessness",
            "sedation",
            "social openness",
            "talkativeness",
            "temperature fluctuation",
            "time dilation",
            "tremor",
            "urinary retention",
            "vomiting",
            "warmth",
            "≈%@h",
            "%@–%@h",
            "≈%@m",
            "%@–%@m",
            "%@d",
            "%@ wk",
            "Common in %@",
            "Read the barcode or label on the box",
            "Scan Package for Strength",
            "Reads heart rate, blood pressure, and weight from Apple Health.",
            "Shows acetaldehyde buildup on alcohol entries.",
            "Pharmacy",
            "Rx · Controlled",
            "Schedule %@",
            "Prescription only (POM)",
            "Controlled prescription (POM)",
            "Pharmacy medicine (P)",
            "General sales list (GSL)",
            "Pharmacy / Prescription (P / POM)",
            "Over-the-counter (OTC)",
            "Prescription only (Rx)",
            "Pharmacy only",
            "Controlled prescription",
            "Controlled / Unapproved",
            "Approved medicine",
            "Regulatory source",
            "Medication Abroad",
            "Find local brand names and Rx/OTC status abroad",
            "Search by active ingredient or a brand name from home.",
            "Home Region",
            "Destination",
            "Swap Countries",
            "Countries",
            "Local generic name: %@",
            "WHO ATC: %@",
            "Active Ingredient",
            "Home",
            "Dispensing Status",
            "No regulatory status indexed for this country.",
            "No local brand names indexed for %@.",
            "Ask a pharmacist for the active ingredient: %@.",
            "Brands in %@",
            "At home: %@",
            "Common Medications",
            "Your Meds & Common",
            "Reference listing — check local customs and embassy rules before traveling; not legal or medical advice.",
            "Catalog snapshot: %@",
            "^[%lld duplicate dose](inflect: true) already in journal",
            "^[%lld entry](inflect: true) skipped (missing substance or invalid dose)",
            "No new entries imported. ^[%lld duplicate dose](inflect: true) already in your journal.",
            "No valid entries found. ^[%lld entry](inflect: true) skipped.",
            "No new entries found in this file.",
            "^[%lld dose](inflect: true) across ^[%lld substance](inflect: true)",
            "^[%lld scheduled med](inflect: true)",
            "Imported %@.",
            "Date range: %@.",
            "Skipped: %@.",
            "Bearable",
            "Open Bearable, then go to Settings ▸ Export Data",
            "Choose CSV export and save the file",
            "Choose the saved file below to map its columns",
            "Connect Apple Health directly to read body weight, heart rate, and blood pressure on sessions",
            "Medication history exported from another app as CSV can also be picked below",
            "Tap Export… and save the file",
            "CSV or TSV spreadsheets from Bearable, Excel, Numbers, or Google Sheets (you'll map columns next)",
            "Look for a file like “%@” in Recents.",
            "Choose CSV File Instead",
            "Doses Imported",
            "Scheduled Meds",
            "Date Range",
            "A Piru file, PsychonautWiki, Bearable CSV, or encrypted backup",
            "Supports Piru JSON, encrypted .piruenc backups, PsychonautWiki Journal, PsyLog, DrugsPRO, and CSV/TSV spreadsheets.",
            "How to Export From Another App",
            "Example filename: %@",
            "Combine substances taken together",
            "Add or remove your own substances",
            "Modeled tolerance & recovery",
            "Piru on Android, Mac, and iPhone",
            "Show body-load curves on the timeline",
            "Create a combination product in Add a Med to log multi-ingredient pills or stacks in one tap.",
            "Create custom substances from Quick Log search or with +, and swipe left on any row in Custom Substances to delete it.",
            "You've logged this on multiple days. View estimated receptor adaptation and recovery in Insights ▸ Modeled Tolerance.",
            "Download Android or Mac builds and check the latest release anytime at piruapp.com.",
            "Open View Options (the filter menu) in Timeline view to draw modeled body-load curves beside each dose.",
            "Open Tolerance",
            "Open piruapp.com",
            "Turn On Curves",
            "Modeled clearance ~%@",
            "By glass or g",
            "Hide From Timelines",
            "Keeps chosen substances off timeline curves while leaving their entries in the Journal.",
            "In Your Journal",
            "No Logged Substances",
            "Search above to choose substances to hide from timeline curves.",
            "Entries stay visible in your Journal, Search, and Insights. Only their timeline curves are hidden.",
            "Morning check-in",
            "How did yesterday go?",
            "Alarm",
            "Alarm on",
            "Rings an alarm at each time, even in Silent or Focus mode.",
            "Alarms are turned off in Settings. Piru will send a regular notification instead.",
            "Since a device left or was removed, devices on your Apple Account aren't added automatically. Turn this back on to let them join this journal again.",
            "Entries, medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies.",
            "Log Medication",
            "Logs the medication dose from an alarm.",
            "Alarm ID",
            "Slot Minutes",
            "Profile ID",
            "Marks today's medication reminder skipped.",
            "Skip Target",
            "Stop Alarm",
            "Snooze",
            "Alarm Sound",
            "For meds with Alarm turned on.",
            "Chime",
            "Marimba",
            "Glass",
            "Sunrise",
            "Tap a sound to hear it. Default is the iPhone’s own alarm sound, which only plays when an alarm rings.",
            "Stops the ringing medication alarm.",
            "With active %@, total reaches heavy range (~%@)",
            "est. %@ active · heavy ≥ %@",
            "Warn on Milder Active Interactions",
            "Also flags unsafe and caution interactions against active doses in the Quick Log tray.",
            "1 ingredient",
            "%lld ingredients",
            "%@, %@",
            "Expands ingredients",
            "Collapses ingredients",
            "Logs the dose without a numeric amount.",
            "Saved without a numeric dose. Draws a dotted timing curve; excluded from body load, totals, and tolerance.",
            "Logs the dose with no number. Draws a dotted timing curve; excluded from body load, totals, and tolerance.",
            "Adjusts between a little and a lot",
            "Peak %@ · Tmax %@",
            "Peak at %@, %@ after dose",
            "Blood level",
            "Felt effect",
            "Effect curve",
            "Shows felt effect curve overlay",
            "Hides felt effect curve overlay",
            "Prodrug Conversion",
            "%lld%% converted",
            "Converted",
            "Converted · Peak ~%@",
            "Prodrug conversion curve for %@ to %@",
            "%@ half-life %@, %@ half-life %@",
            "Intermediate",
            "Rapid",
            "Ultrarapid",
            "Not set",
            "Metabolizer status highlights matching pharmacogenetic notes on substance pages. Modeled curves remain unchanged.",
            "Matches your %@ status: %@",
            "Reference highlight only — modeled curves remain unchanged.",
            "Energy Drink",
            "Large Energy Drink",
            "Cola",
            "Usual bedtime",
            "Use default (%@)",
            "Used to estimate caffeine remaining at bedtime.",
            "Bedtime Caffeine",
            "Bedtime %@",
            "Adjust bedtime",
            "Estimated at %@",
            "%lld%% of %@ mg",
            "Estimated %lld mg of caffeine remaining at bedtime, %@",
            "< 50 mg",
            "< 25 mg",
            "Already below",
            "Estimate from caffeine's ~%@ modeled half-life. Individual clearance varies.",
            "Undo Skip",
            "Fixed Times",
            "Time Window",
            "Window Start",
            "Opens at",
            "Take by",
            "Before Cutoff",
            "1 hour",
            "2 hours",
            "Window opens at %@",
            "Take by %@",
            "Take %1$@: %2$@ by %3$@.",
            "Take %1$@: %2$@ by %3$@. Next: %4$@.",
            "Window start must be before the cutoff time.",
            "Marked missed after %@, still loggable if taken late.",
            "Reminds at %@ only if not yet logged.",
            "Rings an alarm at %@ only if not yet logged.",
            "Alarms are turned off in Settings. Piru will send a regular notification at %@ if not yet logged.",
            "Every N hours",
            "Every %lld hours",
            "Shift next dose from last taken",
            "Starting Time",
            "First dose",
            "Shifts from last dose",
            "Repeats every %lld hours.",
            "Taking a dose late shifts the next due time and reminder forward from when you logged it.",
            "Routes",
            "Add Route",
            "Clear Route Override",
            "Remove Route",
            "Select a route to personalize its dose ranges and duration. A dot marks routes with custom values.",
            "Interaction Classes",
            "From Category",
            "Override Classes",
            "Uses the substance's category to check for drug interactions.",
            "Selected classes replace the category fallback when checking interactions.",
            "Alpha-2 Agonist",
            "Barbiturate",
            "Beta-Blocker",
            "MAOI",
            "Nitrate / Nitrite",
            "PDE5 Inhibitor",
            "QT-Prolonging",
            "SNRI",
            "SSRI",
            "Serotonergic",
            "TCA",
            "Packs",
            "Per pack",
            "pack",
            "packs",
            "Saves this pack size on the item for future restocks.",
            "Optional strength distinguishes multiple strengths of the same substance and converts mg doses.",
            "Changing On hand logs a correction. Setting Full supply, Single dose, Alert below, Pack size, or Strength to 0 disables it.",
            "Dismiss tip",
        }
    )
    # The medical category chip on a library row.
    NEW_KEYS.update(
        {
            "Anticoagulant",
            "ADHD & CNS",
            "Addiction med",
            "Anesthetic",
            "Dermatological",
            "Muscle Relaxant",
            "Neurological",
            "Ophthalmic",
            "Urological",
        }
    )
    # Public web links, AI & Agents, Shortcuts read actions and the Mac menu bar.
    NEW_KEYS.update(
        {
            "Show Piru in Menu Bar",
            "Open at Login",
            "Piru stays in the menu bar after its window closes.",
            "Open Login Items",
            "Quit Piru",
            "next phase in %@",
            "The session's phase in the menu bar, and opening at login",
            "Public Web Link",
            "A page anyone with the link can open. Encrypted on your device.",
            "Create Link…",
            "Live · auto-updating",
            "Snapshot",
            "Expires in ^[%lld day](inflect: true)",
            "Expires in ^[%lld hour](inflect: true)",
            "Expires within the hour",
            "Expired",
            "Copy Link",
            "Update Link",
            "Updating…",
            "Delete Link",
            "Deleting…",
            "Delete this link?",
            "Anyone who opens it sees that it's gone. A deleted link can't be brought back.",
            "The link is off this device. Piru asks the server to delete it again the next time it opens.",
            "Names on the Link",
            "^[%lld dose](inflect: true) · ^[%lld note](inflect: true)",
            "With these choices, the link would show no doses.",
            "On the Link",
            "Times",
            "Since First Dose",
            "Clock Times",
            "Session Title",
            "Heart Rate in Notes",
            "Background Meds",
            "Auto-Update While Active",
            "While the session is active, the link follows your edits. It stops once the session ends.",
            "Link Lasts",
            "While Viewed",
            "7 Days",
            "30 Days",
            "Removed ^[%lld day](inflect: true) after the last time someone opens it.",
            "A link opened more often stays up until you delete it. Deleting Piru doesn't delete it.",
            "Create Link",
            "Creating…",
            "Encrypted on your device · hosted at %@",
            "Offline Link",
            "Copy Offline Link",
            "Share Offline Link",
            "The whole session is in the link itself. Nothing is uploaded, and it can't be updated or deleted.",
            "Server Settings",
            "Name a share server for your relay to make links that can be updated and deleted.",
            "Public links are made from your own journal.",
            "Your own relay has no share server set.",
            "This device has lost its server address. Set it in Settings to make links.",
            "This session is too long for a link. It fits without notes.",
            "This session is too long for a link. It fits without background meds.",
            "This session is too long for a link. It fits without heart rate.",
            "This session is too long for a link.",
            "This link is already being updated.",
            "The link is gone from the server. It expired or was deleted on another device.",
            "The server didn't accept this device's key for the link.",
            "Too many links from this network. Try again in ^[%lld minute](inflect: true).",
            "Too many links from this network. Try again later.",
            "The server is busy. Try again in ^[%lld minute](inflect: true).",
            "The server is busy. Try again later.",
            "The server couldn't make a new link. Try again.",
            "This server needs a newer version of Piru.",
            "That address doesn't answer as a Piru share server.",
            "The server has a certificate this device doesn't trust.",
            "The server didn't answer. Check your connection and try again.",
            "The server refused the request (error %lld).",
            "Piru couldn't save the link. Try again.",
            "Something went wrong. Try again.",
            "Live link",
            "Link shared",
            "Shows the session's public web link",
            "Public Links",
            "Public web links to your sessions are hosted here. Each is encrypted on your device, and the key stays in the link.",
            "Share Server",
            "Share server address",
            "Use This Server",
            "Stop Using a Share Server",
            "New public links are hosted at %@. Links made before stay on their own server.",
            "The server that hosts public web links, running piru-shares. Without one, a session goes out as an offline link that carries it whole.",
            "Enter the server's name, like shares.example.org.",
            "Your ^[%lld public web link](inflect: true)",
            "Deleted from the server too, so they stop opening. A server that can't be reached now is asked again later.",
            "Public Links Still Up",
            "^[%lld public web link](inflect: true) couldn't be deleted from the server yet. Piru keeps asking while it stays open.",
            "^[%lld public web link](inflect: true) couldn't be deleted from the server yet. Piru asks again the next time it opens with a connection.",
            "AI & Agents",
            "What agents and Shortcuts may read, changes waiting for you, and activity",
            "Piru couldn't read this device's agents file, so every agent is paused and Shortcuts can't read your journal.",
            "Reset Agents",
            "Reset Agents?",
            "Every agent is removed and its token stops working. Shortcuts go back to their defaults. Your journal is untouched.",
            "Pause All Agents",
            "While paused, every agent's call is refused. Shortcuts follow their own switch.",
            "Agents such as Claude connect to Piru for Mac, which lists them and asks you before they change anything. Here, Shortcuts can read your journal.",
            "Agents",
            "Add Agent",
            "An agent reads only what you allow it, and its token works on this Mac alone.",
            "Revoked",
            "Last used %@",
            "Never used",
            "Shortcuts Can Read Your Journal",
            "What Shortcuts Can Read",
            "Piru's Shortcuts actions, such as Get Piru Brief, read only what you allow here. Logging a dose from a shortcut is not affected.",
            "Every call an agent or a shortcut made, and what Piru answered. The log keeps no values: no substance, amount or note.",
            "A shortcut can pass what it reads to any app or service it uses.",
            "The substance catalog and its interaction rules. Nothing from your journal.",
            "What's Active Now",
            "Doses still acting, their phases, and how they interact.",
            "Past sessions and doses.",
            "Your whole history.",
            "Your tolerance estimate for each kind of substance.",
            "Usage summaries and how your routine was kept.",
            "Everything you typed: notes, summaries, effects and tags.",
            "Stock & Routine",
            "What you have on hand and your meds schedule.",
            "Vitals",
            "Heart rate and body weight.",
            "Where each dose was logged.",
            "substance info",
            "active now",
            "history",
            "insights",
            "notes",
            "stock",
            "vitals",
            "places",
            "Reads nothing",
            "How Far Back",
            "1 Year",
            "Token",
            "Copy Token",
            "Piru keeps only a fingerprint of this token, so it won't be shown again. Give it to the agent now.",
            "What It Reads",
            "Stock & Routine is on because this agent may restock: it can't add to stock it can't read.",
            "Private Details",
            "Answer While Piru Is Locked",
            "While Piru is locked, an agent allowed to answer can read but never change anything.",
            "What It Changes",
            "Changes",
            "Can't Write",
            "Asks Each Time",
            "Writes Within Limits",
            "This agent only reads.",
            "Each change waits in Piru until you approve it. Nothing is written before that.",
            "Changes are written at once, within the limits below.",
            "Log Doses",
            "Add Session Notes",
            "An agent only adds to your journal. It can't edit or delete anything in it.",
            "Limits",
            "Changes a Day",
            "How Far Back It Can Log",
            "Refuse Dangerous Combinations",
            "A dose the interaction rules rank dangerous with what's active isn't written. When the agent can't see everything that may still be active, its doses wait for you instead.",
            "Changes waiting for your approval count toward the daily limit.",
            "Replace Token",
            "Replace the Token?",
            "The current token stops working at once. You'll give the agent the new one.",
            "Remove Agent",
            "Its token stops working at once, and the changes it has waiting are dropped. Its past calls stay in the activity log.",
            "Nothing Waiting",
            "When an agent that asks each time wants to change your journal, the change waits here.",
            "Log a Dose",
            "Add a Note",
            "The interaction rules rank this dose dangerous with what you've logged.",
            "Approve",
            "Reject",
            "Not Approved",
            "This change is gone: it expired, or the journal on screen changed since it was asked for.",
            "Unlock Piru to approve changes.",
            "This agent may no longer make this change.",
            "This agent has used all its changes for the last 24 hours.",
            "The time of this change is outside what this agent may write.",
            "The interaction rules rank this dose dangerous with what's active now, and this agent's settings refuse such a dose. You can log it yourself.",
            "Piru doesn't know this substance.",
            "The amount's unit doesn't fit this substance.",
            "Piru couldn't make this change.",
            "This change would now save something different from what was shown. Ask the agent to propose it again.",
            "No Activity",
            "Calls from agents and shortcuts appear here.",
            "Show More",
            "Unknown token",
            "Answered",
            "Refused: token not accepted",
            "Refused: Shortcuts can't read your journal",
            "Refused: not allowed for this agent",
            "Refused: Piru was locked",
            "Refused: agents paused",
            "Refused: too many calls",
            "Refused: out of changes for today",
            "Refused: outside this agent's limits",
            "Refused: dangerous combination",
            "Refused: changed since it was shown",
            "Failed: %@",
            "Substance: %@",
            "(asked as “%@”)",
            "Salt form: %@",
            "Amount: %@",
            "unknown",
            "(asked as %@)",
            "unit is Piru's default",
            "Piru's default",
            "Time: %@",
            "Stomach: %@, not kept: only an oral dose records it",
            "Note: %@",
            "Goes to the session running when you approve, or the latest one.",
            "Kind: %@",
            "Observation",
            "Shulgin rating: %@",
            "Mood: %@",
            "Energy: %@",
            "Social: %@",
            "Worked: %@",
            "Effects: %@",
            "Item: %@",
            "Add: %@",
            "in the item's own unit",
            "Get Active State",
            "Reads what is active now: each dose's phase, modeled elimination and interactions, without opening Piru.",
            "Get what is active now as ${format}",
            "Get Recent Sessions",
            "Reads your recent sessions and their doses, without opening Piru.",
            "Get sessions from the last ${days} days",
            "Get Tolerance",
            "Reads the tolerance model's estimate for each receptor class your logged doses reach, without opening Piru.",
            "Get tolerance for ${substance}",
            "Check Interactions",
            "Checks a substance against another, against what is active now, or both, by the interaction rules and measured findings. Saves nothing.",
            "Check interactions of ${substance} with ${secondSubstance}",
            "Look Up Substance",
            "Reads Piru's catalog entry for a substance: names, the dose ranges and durations its sources state, half-life and pharmacology.",
            "Look up ${substance}",
            "Get Insights Summary",
            "Reads counts over the last days: doses, sessions, the substances logged most and scheduled medications, without opening Piru.",
            "Get insights for ${range}",
            "Get Piru Brief",
            "Makes a short brief of your journal for a language model in the next step of a shortcut, without opening Piru.",
            "Save Session Note",
            "Saves a note to your current session without opening Piru.",
            "Save ${text} to the current session",
            "Format",
            "JSON",
            "Only sessions with a dose of this substance.",
            "Include Notes",
            "Adds session titles, summaries and notes when Settings ▸ AI & Agents lets Shortcuts read notes.",
            "Adds session notes and summaries when Settings ▸ AI & Agents lets Shortcuts read notes.",
            "Only the classes this substance contributes to.",
            "Leave empty to check without an amount.",
            "Second Substance",
            "Checked as if taken at the same time.",
            "Include What Is Active",
            "Also checks against the doses active now.",
            "Only this route's dose ranges and durations.",
            "Last 30 Days",
            "Last 90 Days",
            "Covers",
            "Brief",
            "What Is Active Now",
            "The Last 7 Days",
            "The Last 30 Days",
            "Dry Run",
            "Checks the dose against what is active and returns what the models say about it, saving nothing.",
            "Shulgin Rating",
            "0 (±) to 4 (++++).",
            "-3 low to +3 high.",
            "-3 sedated to +3 stimulated.",
            "-3 alone to +3 social.",
            "-1 less than usual, 0 about right, +1 more.",
            "Effects by name, as the note sheet lists them: euphoria, nausea, time dilation.",
            "Nothing logged is active right now.",
            "what is active",
            "%@ and what is active",
            "Choose a second substance, or turn on Include What Is Active.",
            "The tolerance model shows no shift.",
            "Tolerance model: %@ at about %lld%% of the naive response at a usual dose.",
            "Interaction rules match %@ with %@, but are unlikely to matter at these doses and times.",
            "No interaction rule covers %@, so Piru has no data on it.",
            "No interaction rule matches %@ with %@.",
            "Piru's catalog entry for %@.",
            "Your Piru brief is ready.",
            "Nothing was saved. Piru would log %@.",
            "Saved a note to the session from %@.",
            "Piru is locked. Unlock Piru and run the shortcut again.",
            "Shortcuts may not read your journal. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read this. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read the substance catalog. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read what is active now. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your history. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read the tolerance model. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your usage insights. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your notes. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your inventory. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your vitals. Allow it in Piru under Settings ▸ AI & Agents.",
            "Shortcuts may not read your places. Allow it in Piru under Settings ▸ AI & Agents.",
            "Piru answered many shortcuts in the last minute. Try again in a minute.",
            "Piru's catalog has no substance by that name.",
            "Piru could not answer with the values this shortcut gave it.",
            "Piru could not answer this shortcut.",
            "A note needs text, a rating or an effect.",
            "A note holds at most %lld characters.",
            "%@ takes a whole number from %lld to %lld.",
            "A note holds at most %lld effects.",
            "Piru’s effect list has no “%@”.",
            "This device can’t add notes to that session.",
            "^[%lld dose](inflect: true) active: %@.",
            "^[%lld interaction warning](inflect: true) with %@. Strongest: %@.",
            "^[%lld measured pharmacokinetic interaction](inflect: true) with %@.",
            "No sessions in the last ^[%lld day](inflect: true).",
            "^[%lld session](inflect: true) in the last ^[%lld day](inflect: true).",
            "Shortcuts may read only the last ^[%lld day](inflect: true).",
            "^[%lld dose](inflect: true) on ^[%lld day](inflect: true), ^[%lld substance](inflect: true).",
            "Your Piru brief covers ^[%lld dose](inflect: true) in the last ^[%lld day](inflect: true).",
            "Your history, up to ^[%lld day](inflect: true) back.",
            "^[%lld Day](inflect: true)",
            "^[%lld agent change](inflect: true) waiting for approval",
            "Piru keeps the last ^[%lld call](inflect: true), on this device alone.",
            "the moment the agent asked",
            "This session is larger than the server accepts.",
            "Removed ^[%lld day](inflect: true) after the last view",
            "Get a Piru brief: ${preset}",
            "Piru opens at login once it is allowed in System Settings ▸ General ▸ Login Items & Extensions.",
            "agents.shortcutsApp",
            "The socket path is ^[%lld byte](inflect: true), longer than the 103 macOS allows.",
            "MCP Server",
            "Let Agents on This Mac Connect",
            "Claude, Codex and other MCP clients reach Piru through piru-mcp, which comes inside the app.",
            "Helper",
            "Each agent connects with the token Piru shows when you add it under Agents, and reads only what you allow it.",
            "Also Answer over HTTP",
            "For clients that cannot start piru-mcp. Only apps on this Mac can reach it.",
            "Port",
            "Choose a port from 1024 to 65535.",
            "Listening at http://127.0.0.1:%@/mcp",
            "Starting…",
            "Not listening",
            "Connect a Client",
            "Replace PASTE_YOUR_PIRU_TOKEN with the token Piru showed when you made the grant.",
            "Claude Desktop",
            "Claude Code",
            "Codex",
            "Other Clients",
            "Other Clients over HTTP",
            "Claude Code over HTTP",
            "Into claude_desktop_config.json",
            "A command to run once in Terminal",
            "Into ~/.codex/config.toml",
            "JSON for the client's MCP settings",
            "Agents: off",
            "Agents: starting…",
            "Agents: ready, none connected",
            "Agents: %lld connected",
            "Agents: not reachable",
            "This build of Piru has no shared folder for agents. Reinstall Piru from its download.",
            "Another copy of Piru is already answering agents. Quit it, then turn this on again.",
            "A file that is not Piru's sits where the socket goes. Piru leaves it alone; remove it to continue.",
            "Port %@ is in use by another app. Choose another port.",
            "Agents could not start: %@",
            "Let Agents Elsewhere Sign In",
            "Agents reach Piru through an https tunnel you run, such as Cloudflare Tunnel or Tailscale Funnel. Each sign-in waits for your yes in Piru.",
            "Tunnel Address",
            "Local Port",
            "Server Address",
            "Point the tunnel at http://127.0.0.1:%@. Piru answers only requests made to the tunnel's address.",
            "Answering at %@",
            "Waiting for the tunnel's address",
            "The address starts with https://.",
            "That is not a web address.",
            "Give the address alone, without a path such as /mcp.",
            "The address is the tunnel's public name, not this Mac's or an IP address.",
            "Signed in from %@. Remove it to sign it out; it can sign in again only when you approve it in Piru.",
            "Signed In",
            "You can close this tab.",
            "Sign-In Ended",
            "This sign-in is over. Start again from your agent.",
            "Wrong Browser",
            "Open this page in the browser that started the sign-in.",
            "Too Many Sign-Ins",
            "Piru is refusing sign-ins for a minute. Try again shortly.",
            "Sign-In Refused",
            "The sign-in request is malformed.",
            "The sign-in names no valid client: its client_id must be the https URL of its metadata document.",
            "The sign-in names no valid redirect_uri: it must be an https address, or a loopback one.",
            "The client's metadata does not list this redirect_uri.",
            "Sign In an Agent",
            "Connect an Agent…",
            "Ready for one sign-in until %@",
            "Piru accepts a sign-in only in the five minutes after you choose Connect an Agent.",
            "Approve a Sign-In",
            "Type the Code Your Browser Shows",
            "An agent's sign-in page shows a code. Typing it here picks the sign-in you started; Piru shows nothing about one you didn't.",
            "That code matches no sign-in. ^[%lld try](inflect: true) left.",
            "Too many wrong codes. Every waiting sign-in was declined; new ones can start in five minutes.",
            "That sign-in ended before you approved it. Start it again from the agent.",
            "Decline",
            "An Agent Is Signing In",
            "Open it from Piru in the menu bar, then type the code its page shows.",
            "Approve in Piru",
            "To let %@ (%@) in, type this code in Piru on your Mac. This page moves on by itself once you answer.",
            "Not Ready for a Sign-In",
            "In Piru on your Mac, open Settings ▸ AI & Agents, choose Connect an Agent, then start the sign-in again.",
            "Too many wrong codes were typed in Piru. Try again in a few minutes.",
            "Piru could not get this agent's details. Try again from the agent.",
            "^[%lld agent](inflect: true) waiting to sign in",
            "No Sign-In Waiting",
            "An agent's sign-in lasts ten minutes. Start it again from the agent.",
            "^[%lld more agent](inflect: true) waiting to sign in after this one.",
            "Agent",
            "Signing In From",
            "Answers Go To",
            "An Agent Wants to Connect",
            "Its answer goes to an app on the computer that started the sign-in. Approve only if you started it yourself, just now.",
            "Approve only if you started this sign-in yourself, just now, from %@.",
            "It changes nothing in your journal. You can change what it reads, or remove it, in Settings ▸ AI & Agents.",
            "Connect %@?",
            "Names appear as they do in your journal, renamed ones included. A renamed substance still shows its effect curve and dose times.",
        }
    )
    NEW_KEYS.update(
        {
            "By Dose",
            "Own Peak",
            "Curves compare across substances: a heavy dose of one stands taller than a light dose of another.",
            "Each substance's highest point reaches the top, so every curve reads against itself.",
            "Session Curve Heights",
            "Full Screen",
            "Repeated Doses",
            "Each Dose",
            "Combined",
            "Heights",
            "Title",
            "Graph Options",
            "Clear Reading",
            "Touch the graph to read it at that moment. Pinch to zoom.",
            "Zoom Out",
            "Zoom In",
            "Position",
        },
    )
    # Journal Tools (Settings ▸ Devices & Backup)
    NEW_KEYS.update(
        {
            "Journal Tools",
            "Duplicates, units, times, moving and splitting out entries",
            "Based on piru-tools by lammersbjorn.",
            "Journal Tools in Devices & Backup, based on piru-tools. Copyright © 2026 lammersbjorn.",
            "A shortcut can replace only this device's own profile. Choose Merge, or replace this profile's journal in Piru, under Devices & Backup.",
            "Before a Journal Tool",
            "Check Journal",
            "Dates",
            "No problems found",
            "Extra copies of ^[%lld entry](inflect: true)",
            "The same dose within 60 seconds of another, µg and μg read as one.",
            "Units a substance was rarely logged in.",
            "Some entries write µ as the micro sign, others as the Greek letter μ.",
            "Names neither the library nor your custom substances know.",
            "Exact Duplicates",
            "Near Duplicates",
            "More Than a Day Ahead",
            "Amount of 0",
            "Negative Amounts",
            "Unusual Units",
            "Two Spellings of µg",
            "Unknown Substances",
            "Sessions Over 24 Hours",
            "Empty Sessions",
            "Remove Duplicates",
            "Move to Another Substance",
            "Fix Units",
            "Shift Times",
            "Split Out",
            "Keep one copy of each entry logged twice.",
            "Move entries logged under one name to another.",
            "Convert between µg, mg and g, or rename a unit.",
            "Move entries earlier, later or to another day.",
            "Save entries to a backup file of their own, then remove them if you want.",
            "Only Some Dates",
            "Before any change, Piru saves a copy of your journal to Saved Copies.",
            "Nothing Changed",
            "A copy of your journal from before is in Saved Copies.",
            "Piru couldn't save a copy of your journal first, so nothing changed.",
            "Include Near Duplicates",
            "Remove Empty Sessions",
            "Copies to Remove",
            "Can't Change Here",
            "The copy that stays is the one in the larger session, else the earliest.",
            "Remove ^[%lld Entry](inflect: true)",
            "Will Match Another Entry",
            "Entries to Move",
            "Move ^[%lld Entry](inflect: true)",
            "Also Move",
            "Favorites and Quick Log Doses",
            "Every favorite, med and inventory item of the substance moves, whatever dates you chose.",
            "Left As They Are",
            "Entries to Change",
            "Entries already in that unit, units that don't convert, unknown doses, doses logged by volume and entries this device can't change stay as they are.",
            "Change ^[%lld Entry](inflect: true)",
            "Convert",
            "Rename Unit",
            "New Unit",
            "Multiply By",
            "Converts within one kind of unit: µg, mg and g, or mL.",
            "Writes the new unit and multiplies each amount, 1 leaving it as it is.",
            "Before 1970 or After 2100",
            "More Than an Hour Ahead",
            "Entries can't move before 1970 or after 2100. Choose fewer entries or a smaller shift.",
            "Entries stay in their sessions.",
            "Shift By",
            "Move to Date",
            "Direction",
            "Later",
            "Earlier",
            "Move Session Notes Too",
            "The earliest entry moves to this day and the rest keep their distance from it, each at the same time on the clock.",
            "Export ^[%lld Entry](inflect: true)",
            "Remove ^[%lld Entry](inflect: true) From This Journal",
            "They're in the file you saved. Sessions left empty are removed with them.",
            "Whole Sessions",
            "Partial Sessions",
            "Include Custom Substances",
            "In the File",
            "A whole session keeps its title, notes and check-ins. A partial one carries only the chosen entries.",
            "Prohibited",
            "Analog ban",
            "Decriminalized",
            "Precursor",
            "Unscheduled",
            "Precursor controlled",
            "Covered by analog law",
            "Regulatory Status",
            "regulatory",
            "Machine-translated from %@",
        }
    )
    NEW_KEYS.update(
        {
            "Make Piru fit your routine",
            "Change any of this later in Settings.",
            "Share sessions with friends",
            "See each other's timelines side by side.",
            "Classic Piru",
            "Dark Instrument",
            "Rose, light or dark with your phone.",
            "Neutral graphite, always dark.",
            "Preview Piru",
            "Skip to Empty Journal",
            "Sessions in the demo journal can't be shared.",
            "Opens in Your Journal",
            "Settings, custom substances, profiles, sync, sharing and imports change your own journal, not the demo.",
            "Start My Journal",
            "Log anything in one tap",
            "Search by name or brand",
            "Dose, time and context",
            "Or scan the box",
            "Read the journal your way",
            "Tools for what you take",
            "Find anything",
            "Tap + on any tab to record a medication, a supplement or a drink.",
            "Type a few letters of a name or a brand. The demo typed one for you.",
            "Set the amount and the time, and note food or tags. Stage several to log them together.",
            "Point the camera at a medication box and Piru reads the name and strength.",
            "Show it as a timeline, by day or grouped by substance, and jump to any date.",
            "The box on the left of the bar opens Inventory.",
            "Interactions, inventory, half-lives and more. Friends you share sessions with are in Settings ▸ Sharing.",
            "Interactions, inventory, half-lives and more, all working from your own journal.",
            "Look up any substance in the library, or any entry in your journal.",
            "Demo journal · %lld of %lld",
            "Skip the tour and start my journal",
            "Explore Demo",
            "Demo Mode",
            "Replay Tour",
            "A five-hour focus block with no afternoon crash.",
            "Clear head all morning, resting heart rate steady.",
            "Compare this quarter's bloodwork with the last one.",
            "Energy stayed even all five days between injections.",
            "Focus holds until 4 PM on 36 mg. Should we stay at this dose?",
            "No caffeine after 1 PM and resting heart rate stayed flat.",
            "Progesterone before bed keeps sleep steady.",
            "Short sleep. The morning took longer to clear.",
            "Starting deep work was easier before noon.",
            "Steady focus through early afternoon.",
            "The afternoon espresso pushed sleep back a little.",
            "Took it late with extra coffee. Scattered after 2 PM.",
            "Trough estradiol is 184 pg/mL. Keep 4 mg every 5 days?",
            "Your journal, read back",
            "What Changed? sets two stretches of your diary side by side, so a shift in a rating is easy to see.",
            "7-Day Effects models the last week from your log: each day's effects, tolerance and sleep.",
            "Hormone Levels models where your levels sit between doses.",
            "In Your Body models what is active right now and how it fades.",
        }
    )
    print("--- Piru main app catalog ---")
    n, added, missing = apply_translations(
        project_root / "Piru/Localizable.xcstrings",
        T,
        insert_keys=NEW_KEYS,
        extra_languages=EXTRA_LANGUAGES,
    )
    print(f"Translated: {n}  (inserted {len(added)} new key(s))")
    for a in added:
        print(f"  + {a!r}")
    print(f"Missing: {len(missing)}")
    for m in missing[:30]:
        print(f"  - {m!r}")

    print()
    print("--- Widget catalog ---")
    # Widget reuses many Shared model strings (RouteOfAdministration, DoseFrequency, etc.)
    # Keep the widget's insert set to just the handful of strings the widget target
    # actually shows, so it stays a small subset.
    WIDGET_NEW_KEYS: set[str] = {
        "Nothing active",
        "%lld active",
        "Since %@",
        "No entries yet",
        "Last entry",
        "Nothing due",
        "Due now",
        "Next reminder",
        "%lld of %lld today",
        "%lld items",
        # StopMedAlarmIntent, which Shared/ compiles into this target.
        "Stop Alarm",
        "Alarm ID",
        "Stops the ringing medication alarm.",
        # TakeMedIntent's failure.
        "The journal could not be opened.",
        # The Live Timeline widget.
        "Live Timeline",
        "See where you are on your current session's curves.",
    }
    widget_dict = {**T, **WT}
    n, added, missing = apply_translations(
        project_root / "PiruWidget/Localizable.xcstrings",
        widget_dict,
        insert_keys=WIDGET_NEW_KEYS,
        extra_languages=EXTRA_LANGUAGES,
    )
    print(f"Translated: {n}  (inserted {len(added)} new key(s))")
    for a in added:
        print(f"  + {a!r}")
    print(f"Missing: {len(missing)}")
    for m in missing:
        print(f"  - {m!r}")

    print()
    print("--- Live Activity catalog ---")
    # The Live Activity target has its own catalog and, like the widget, reuses
    # Shared strings. A string new to this target goes in this set, or arrives
    # with a build's extraction (`--extract`), and this pass fills it.
    ACTIVITY_NEW_KEYS: set[str] = {
        "Snoozed",
        # StopMedAlarmIntent, which Shared/ compiles into this target.
        "Stop Alarm",
        "Alarm ID",
        "Stops the ringing medication alarm.",
    }
    n, added, missing = apply_translations(
        project_root / "PiruLiveActivityExtension/Localizable.xcstrings",
        {**T, **WT},
        insert_keys=ACTIVITY_NEW_KEYS,
        extra_languages=EXTRA_LANGUAGES,
    )
    print(f"Translated: {n}  (inserted {len(added)} new key(s))")
    for a in added:
        print(f"  + {a!r}")
    print(f"Missing: {len(missing)}")
    for m in missing:
        print(f"  - {m!r}")

    print()
    print("--- Watch catalog ---")
    n, added, missing = apply_translations(
        project_root / "PiruWatch Watch App/Localizable.xcstrings",
        WATCH_T,
        insert_keys=set(WATCH_T),
        extra_languages=EXTRA_LANGUAGES,
    )
    print(f"Translated: {n}  (inserted {len(added)} new key(s))")
    for a in added:
        print(f"  + {a!r}")

    # DB text is read at runtime, so Xcode cannot extract these keys.
    print()
    print("--- Mechanism of action catalog ---")
    mechanism_catalog = {
        "sourceLanguage": "en",
        "strings": {
            source: {
                "extractionState": "manual",
                "localizations": {
                    "ja": {"stringUnit": {"state": "translated", "value": text}},
                    **(
                        {"ko": {"stringUnit": {"state": "translated", "value": KO_MOA[source]}}}
                        if source in KO_MOA
                        else {}
                    ),
                },
            }
            for source, text in sorted(JA_MOA.items(), key=lambda pair: pair[0].casefold())
            if text
        },
        "version": "1.0",
    }
    write_catalog_if_changed(project_root / MECHANISM_CATALOG, mechanism_catalog)
    print(
        f"Japanese mechanism strings: {sum(1 for text in JA_MOA.values() if text)} of {len(JA_MOA)}"
    )
    print(f"Korean mechanism strings: {sum(1 for source in JA_MOA if source in KO_MOA)}")

    for name, table in JA_PROSE_CATALOGS.items():
        catalog = {
            "sourceLanguage": "en",
            "strings": {
                source: {
                    "extractionState": "manual",
                    "localizations": {"ja": {"stringUnit": {"state": "translated", "value": text}}},
                }
                for source, text in sorted(table.items(), key=lambda pair: pair[0].casefold())
                if text
            },
            "version": "1.0",
        }
        write_catalog_if_changed(project_root / name, catalog)
        print(f"{name}: {len(catalog['strings'])} of {len(table)}")


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")  # a Windows console defaults to a legacy code page
    parser = argparse.ArgumentParser(
        description="Fill the string catalogs from the translation tables, put their keys in"
        " Xcode's order, and fail on a translated string a catalog lacks."
    )
    parser.add_argument(
        "--extract",
        action="store_true",
        help="build with Xcode first, so every string the code localizes is in its catalog"
        " (about eleven minutes)",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="write nothing; only fail on a translated string a catalog lacks",
    )
    arguments = parser.parse_args()
    project_root = Path(__file__).resolve().parent

    if not arguments.check:
        fill(project_root)
        print()
        sync_orders = sync_writes_xcode_order()
        # An Xcode whose sync has its own key order takes the round trip for the order.
        if arguments.extract or (not sync_orders and shutil.which("xcodebuild")):
            print("--- Extracting strings with Xcode (export/import round trip) ---")
            if extract_with_xcode(project_root / "Piru.xcodeproj"):
                # The build's new keys arrive untranslated.
                fill(project_root)
                print()
        if sync_orders:
            print("--- Putting keys in Xcode's order (xcstringstool sync) ---")
            if reorder_catalogs(
                [
                    project_root / name
                    for name in (*INSERT_LISTS, MECHANISM_CATALOG, *JA_PROSE_CATALOGS)
                ]
            ):
                print("Done.")
        elif not shutil.which("xcodebuild"):
            print("(no Xcode here — new keys stay at the end of their catalog)")
        print()

    forgotten = forgotten_keys(project_root)
    if forgotten:
        report_forgotten_keys(forgotten)
        return 1
    print("✔ Every translated string the code shows has its catalog entry.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
