#!/usr/bin/env python3
"""Apply zh-Hans, zh-Hant, es, ko, ja, fr, pt-BR, ru and tr translations to the string catalogs.

Chinese lives in `T` below (English -> (Simplified, Traditional)); Spanish lives in
`localization/es_translations.py` (English -> Spanish), Korean in
`localization/ko_translations.py`, Japanese in `localization/ja_translations.py`,
French in `localization/fr_translations.py`, Brazilian Portuguese in
`localization/pt_br_translations.py`, Russian in `localization/ru_translations.py`,
and Turkish in `localization/tr_translations.py`. Each table applies to the
catalog keys it covers. See the corresponding style guides in `localization/`.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Translations: English -> (Simplified, Traditional)
T = {
    "To share your journal, open someone you've paired with in Profiles.": (
        "要共享你的日记，请在“个人资料”中打开一位已配对的人。",
        "要共享你的日記，請在「個人檔案」中打開一位已配對的人。",
    ),
    "That didn't work. Check your connection and try again.": (
        "未成功。请检查网络连接后重试。",
        "未成功。請檢查網路連線後再試一次。",
    ),
    "Leave Journal": (
        "退出日记",
        "退出日記",
    ),
    "Leave %@'s Journal?": (
        "要退出%@的日记吗？",
        "要退出%@的日記嗎？",
    ),
    "Their journal is removed from this device. Entries you logged in it stay, in a new profile.": (
        "对方的日记会从这台设备上移除。你在其中记录的内容会保留在一个新的个人资料里。",
        "對方的日記會從這台裝置上移除。你在其中記錄的內容會保留在一個新的個人檔案裡。",
    ),
    "Your journal and its settings sync between your devices. People you share with get your doses, sessions and notes only.": (
        "你的日记及其设置会在你的设备之间同步。你共享的对象只能看到你的剂量、会话和备注。",
        "你的日記及其設定會在你的裝置之間同步。你分享的對象只會拿到你的劑量、工作階段和備註。",
    ),
    "This device already has entries. Joining adds them, with this device's meds, stock and settings, to %@'s journal, and its devices get them.": (
        "这台设备上已有记录。加入后，这些记录以及这台设备的药物、库存和设置都会并入“%@”的日记，它的设备也会收到。",
        "這台裝置上已有紀錄。加入後，這些紀錄以及這台裝置的藥物、庫存和設定都會併入「%@」的日記，它的裝置也會收到。",
    ),
    # Sync: the Sharing screen
    "Share My Journal": (
        "共享我的日记",
        "共享我的日記",
    ),
    "Everything": (
        "全部",
        "全部",
    ),
    "Sessions together": (
        "一起的会话",
        "一起的工作階段",
    ),
    "%@ sees": (
        "%@ 能看到",
        "%@ 能看到",
    ),
    "They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.": (
        "从你轻点“共享”的那一刻起，对方就能看到你共享的内容。停止共享后，对方的 Piru 会在下次同步时移除你的日记，对方在其中添加的记录会留在对方那里。",
        "從你點一下「共享」的那一刻起，對方就能看到你共享的內容。停止共享後，對方的 Piru 會在下次同步時移除你的日記，對方在其中加入的記錄會留在對方那裡。",
    ),
    "Couldn't share. Check your connection and try again.": (
        "无法共享。请检查网络连接后重试。",
        "無法共享。請檢查網路連線後再試一次。",
    ),
    "Since": (
        "开始于",
        "開始於",
    ),
    "Waiting for %@ to open Piru.": (
        "正在等待 %@ 打开 Piru。",
        "正在等待 %@ 打開 Piru。",
    ),
    "Stop Sharing": (
        "停止共享",
        "停止共享",
    ),
    "Stop Sharing?": (
        "停止共享？",
        "停止共享？",
    ),
    "Their Piru removes your journal the next time it syncs. Entries they added to it stay with them.": (
        "对方的 Piru 会在下次同步时移除你的日记。对方在其中添加的记录会留在对方那里。",
        "對方的 Piru 會在下次同步時移除你的日記。對方在其中加入的記錄會留在對方那裡。",
    ),
    "Nothing here yet.": (
        "这里还没有内容。",
        "這裡還沒有內容。",
    ),
    "%@'s Journal": (
        "%@的日记",
        "%@的日記",
    ),
    "%@ · Logged by you": (
        "%@ · 由你记录",
        "%@ · 由你記錄",
    ),
    "%@ shares their journal with you": (
        "%@与你共享其日记",
        "%@與你共享其日記",
    ),
    "Shares their journal with you": (
        "与你共享其日记",
        "與你共享其日記",
    ),
    "To share your journal, open someone you've paired with in People.": (
        "要共享你的日记，请在“人”中打开一位已配对的人。",
        "要共享你的日記，請在「人」中打開一位已配對的人。",
    ),
    "%@ · since %@": (
        "%1$@ · 自 %2$@ 起",
        "%1$@ · 自 %2$@ 起",
    ),
    "On %lld devices · shared with %@": (
        "在 %1$lld 台设备上 · 已与%2$@共享",
        "在 %1$lld 台裝置上 · 已與%2$@共享",
    ),
    "On this device · shared with %@": (
        "在这台设备上 · 已与%@共享",
        "在這台裝置上 · 已與%@共享",
    ),
    "Automatic joining is paused because a device was removed. Make sure it's signed out of your Apple Account, then turn it back on.": (
        "有设备被移除，自动加入已暂停。请确认它已退出你的 Apple 账户，然后重新开启。",
        "有裝置被移除，自動加入已暫停。請確認它已登出你的 Apple 帳號，然後重新開啟。",
    ),
    "Turn On Automatic Joining": ("开启自动加入", "開啟自動加入"),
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
    "Joining your journal…": ("正在加入你的日记…", "正在加入你的日記…"),
    "This device's entries, and everything you log here from now on, go to %@'s journal and its devices.": (
        "这台设备的记录，以及之后在这里记下的一切，都会进入%@的日记和它的设备。",
        "這台裝置的紀錄，以及之後在這裡記下的一切，都會進入%@的日記和它的裝置。",
    ),
    "%@ was removed from this journal earlier. On %@, go to Settings ▸ Sharing and tap Reset Sync, then add it again with a new code.": (
        "%@ 之前已被移出这本日记。请在 %@ 上前往 设置 ▸ 共享，轻点“重置同步”，然后用新代码重新添加。",
        "%@ 之前已被移出這本日記。請在 %@ 上前往 設定 ▸ 共享，點一下「重設同步」，然後用新代碼重新加入。",
    ),
    "This device was removed from its journal.": (
        "这台设备已被移出它的日记。",
        "這台裝置已被移出它的日記。",
    ),
    "This device was removed from %@'s journal.": (
        "这台设备已被移出%@的日记。",
        "這台裝置已被移出%@的日記。",
    ),
    "Sync was turned off because the device you removed also removed this one. Your entries are kept on this device. To sync again, join with a code from another device.": (
        "同步已关闭，因为你移除的设备也移除了这台设备。你的记录仍保留在这台设备上。要再次同步，请用另一台设备上的代码加入。",
        "同步已關閉，因為你移除的裝置也移除了這台裝置。你的紀錄仍保留在這台裝置上。要再次同步，請用另一台裝置上的代碼加入。",
    ),
    "Its entries are still here.": ("它的记录仍在这里。", "它的紀錄仍在這裡。"),
    "Sharing": ("共享", "共享"),
    "Keep your journal on your other devices.": (
        "让你的其他设备也有这本日记。",
        "讓你的其他裝置也有這本日記。",
    ),
    "On %lld devices": ("已在 %lld 台设备上", "已在 %lld 台裝置上"),
    "On this device only": ("仅在本设备上", "僅在本裝置上"),
    "Synced %@": ("%@同步", "%@同步"),
    "Your Devices": ("你的设备", "你的裝置"),
    "Only your devices have this journal.": (
        "只有你的设备有这本日记。",
        "只有你的裝置有這本日記。",
    ),
    "Turn Off Sync": ("关闭同步", "關閉同步"),
    "Turn Off Sync?": ("要关闭同步吗？", "要關閉同步嗎？"),
    "This device stops syncing. Your journal stays here and on your other devices.": (
        "这台设备会停止同步。你的日记仍留在这里和你的其他设备上。",
        "這台裝置會停止同步。你的日記仍留在這裡和你的其他裝置上。",
    ),
    "Added": ("添加时间", "加入時間"),
    "Last Synced": ("上次同步", "上次同步"),
    "%@ is in People now. Nothing was joined.": (
        "“%@”现已在“其他人”中。没有设备加入。",
        "「%@」現已在「其他人」中。沒有裝置加入。",
    ),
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
    "On a device that has your journal, go to Settings ▸ Sharing ▸ Add a Device to get a code.": (
        "在已有你的日记的设备上，前往“设置”▸“共享”▸“添加设备”获取代码。",
        "在已有你的日記的裝置上，前往「設定」▸「共享」▸「加入裝置」取得代碼。",
    ),
    # Sync: joining a device and the device list
    "This Device": ("本设备", "本裝置"),
    "Added %@": ("添加于 %@", "加入於 %@"),
    "Add a Device": ("添加设备", "加入裝置"),
    "Keep Add a Device open on your other device.": (
        "请在另一台设备上保持“添加设备”打开。",
        "請在另一部裝置上保持「加入裝置」開啟。",
    ),
    "Add a device to start syncing.": ("添加设备后开始同步。", "加入裝置後開始同步。"),
    "Paste": ("粘贴", "貼上"),
    "Point the Camera app at the code instead. It opens in Piru.": (
        "请改用“相机”App 对准该代码，它会在 Piru 中打开。",
        "請改用「相機」App 對準該代碼，它會在 Piru 中打開。",
    ),
    "Join with a Code": ("用代码加入", "用代碼加入"),
    "Remove %@?": ("要移除“%@”吗？", "要移除「%@」嗎？"),
    "It stops getting changes from this journal. What's already on it stays there.": (
        "它将不再收到这本日记的更改，已有的内容仍留在上面。",
        "它將不再收到這本日記的更改，已有的內容仍留在上面。",
    ),
    "Device Added": ("已添加设备", "已加入裝置"),
    "%@ is getting your journal now.": ("%@ 正在接收你的日记。", "%@ 正在接收你的日記。"),
    "Not Added": ("未添加", "未加入"),
    "Nothing was shared with the other device. To add it, start again with a new code.": (
        "没有与另一台设备共享任何内容。要添加它，请用新代码重新开始。",
        "沒有與另一部裝置分享任何內容。要加入它，請用新代碼重新開始。",
    ),
    "Join code": ("加入代码", "加入代碼"),
    "Expires in %@": ("%@ 后过期", "%@ 後過期"),
    "On the new device, choose Join with a Code in Piru and type this code, or scan it.": (
        "在新设备上打开 Piru，选择“用代码加入”，然后输入或扫描这个代码。",
        "在新裝置上打開 Piru，選擇「用代碼加入」，然後輸入或掃描這個代碼。",
    ),
    "They Match": ("一致", "一致"),
    "They Don't Match": ("不一致", "不一致"),
    "Add %@?": ("要添加“%@”吗？", "要加入「%@」嗎？"),
    "Reset Sync": ("重置同步", "重設同步"),
    "Reset Sync?": ("要重置同步吗？", "要重設同步嗎？"),
    "This device can't read its list of devices, so sync is off. Reset Sync starts a new journal from what's on this device.": (
        "这台设备无法读取它的设备列表，因此同步已关闭。重置同步会用这台设备上的内容开始一本新日记。",
        "這台裝置無法讀取它的裝置列表，因此同步已關閉。重設同步會用這台裝置上的內容開始一本新日記。",
    ),
    "This device starts a new journal from what's on it. Your other devices will need to join again with a code. Nothing on this device is deleted.": (
        "这台设备会用它上面的内容开始一本新日记。你的其他设备需要用代码重新加入。这台设备上的内容不会被删除。",
        "這台裝置會用它上面的內容開始一本新日記。你的其他裝置需要用代碼重新加入。這台裝置上的內容不會被刪除。",
    ),
    "Join %@'s journal?": ("要加入“%@”的日记吗？", "要加入「%@」的日記嗎？"),
    "Check that %@ shows these three words.": (
        "确认“%@”显示的是这三个词。",
        "確認「%@」顯示的是這三個詞。",
    ),
    "Joining…": ("加入中…", "加入中…"),
    "Waiting for %@ to confirm the same words.": (
        "正在等待“%@”确认同样的三个词。",
        "正在等待「%@」確認同樣的三個詞。",
    ),
    "Nothing was joined or shared. To join, start again with a new code.": (
        "没有加入，也没有共享任何内容。要加入，请用新代码重新开始。",
        "沒有加入，也沒有分享任何內容。要加入，請用新代碼重新開始。",
    ),
    "Check that the new device shows these three words.": (
        "确认新设备显示的是这三个词。",
        "確認新裝置顯示的是這三個詞。",
    ),
    "Sync couldn't start on this device. Unlock it and try again.": (
        "同步无法在本设备上启动。请解锁设备后重试。",
        "同步無法在本裝置上啟動。請解鎖裝置後重試。",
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
    "The other device's answer didn't check out. Start again with a new code.": (
        "另一台设备的回应未通过验证。请用新代码重新开始。",
        "另一台裝置的回應未通過驗證。請用新代碼重新開始。",
    ),
    "Joined": ("已加入", "已加入"),
    "Your journal is coming over from your other devices.": (
        "你的日记正在从其他设备传过来。",
        "你的日記正在從其他裝置傳過來。",
    ),
    "Not Joined": ("未加入", "未加入"),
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
    "Blood alcohol uses the average %@ until you do.": (
        "在你添加之前，血液酒精浓度按平均体重 %@ 计算。",
        "在你新增之前，血液酒精濃度按平均體重 %@ 計算。",
    ),
    "%@ of %@ %@ remaining, estimated blood alcohol %@": (
        "剩 %1$@，共 %2$@ %3$@，估算血液酒精浓度 %4$@",
        "剩 %1$@，共 %2$@ %3$@，估算血液酒精濃度 %4$@",
    ),
    "Times since last dose": ("距上次剂量的时间", "距上次劑量的時間"),
    "How pleasant it is likely to feel. Below the baseline is a comedown.": (
        "大概会有多舒服。低于基线即为下头。",
        "大概會有多舒服。低於基線即為下頭。",
    ),
    "How pleasant it is likely to feel. It settles back to the baseline as the effect wears off.": (
        "大概会有多舒服。效果消退后会回到基线。",
        "大概會有多舒服。效果消退後會回到基線。",
    ),
    "How activated or sedated. Below the baseline is sedation.": (
        "有多兴奋或多镇静。低于基线即为镇静。",
        "有多興奮或多鎮靜。低於基線即為鎮靜。",
    ),
    "Above the baseline reads as pleasant, below it as a comedown. An opioid adds warmth of its own but does not cancel a stimulant's comedown.": (
        "高于基线表示舒服，低于基线表示下头。阿片类会带来它自己的暖意，但不会抵消兴奋剂的下头。",
        "高於基線表示舒服，低於基線表示下頭。鴉片類會帶來它自己的暖意，但不會抵消興奮劑的下頭。",
    ),
    "Above the baseline reads as pleasant. Low dopamine stores do not pull Feeling down: they show on the stores chart and weigh on Energy.": (
        "高于基线即为舒适。多巴胺储存偏低不会拉低感受：它显示在储存图上，并拖低精力。",
        "高於基線即為舒適。多巴胺儲存偏低不會拉低感受：它顯示在儲存圖上，並拖低精力。",
    ),
    "Additional source context": ("补充来源背景", "補充來源背景"),
    # substance.wiki dose references (read-only evidence).
    "substance.wiki dose references": ("substance.wiki 剂量参考", "substance.wiki 劑量參考"),
    "These references do not set dose prefills, dose classifications or calculations. They are not dosing recommendations.": (
        "这些参考不会用于预填剂量、划分剂量等级或计算，也不是剂量建议。",
        "這些參考不會用於預填劑量、劃分劑量等級或計算，也不是劑量建議。",
    ),
    "These dose references have been withdrawn. No bands are shown.": (
        "这些剂量参考已撤回，不显示任何区间。",
        "這些劑量參考已撤回，不顯示任何區間。",
    ),
    "No dose references are available in this release.": (
        "此版本没有可用的剂量参考。",
        "此版本沒有可用的劑量參考。",
    ),
    "These proposed bands are editorial hypotheses. Human observations do not establish population-wide intensity bands or a safe upper limit.": (
        "这些拟议区间是编辑假设。人体观察不能确立适用于总体的强度区间或安全上限。",
        "這些擬議區間是編輯假設。人體觀察不能確立適用於總體的強度區間或安全上限。",
    ),
    "Published units": ("来源公布的单位", "來源公布的單位"),
    "Material basis": ("物质量的计量依据", "物質量的計量依據"),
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
    "Evidence and qualifications": ("证据与限定条件", "證據與限定條件"),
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
    "Primary source · metadata only": ("一手来源 · 仅元数据", "第一手來源 · 僅後設資料"),
    "Authoritative reproduction": ("权威转载", "權威轉載"),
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
    "Published timing illustration, read with every phase counted from the dose. It draws your session's curve only when no other source describes this route; unknown timings are not estimated.": (
        "已发表的时间示意，各阶段均自服用起计时。仅当没有其他来源描述该途径时，才用它绘制你的体验曲线；未知时间不会被估算。",
        "已發表的時間示意，各階段均自服用起計時。僅當沒有其他來源描述該途徑時，才用它繪製你的體驗曲線；未知時間不會被估算。",
    ),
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
    "Clock origin": ("计时起点", "計時起點"),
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
    "Resume the game": ("继续游戏", "繼續遊戲"),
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
    "Search Colors": ("搜索颜色", "搜尋顏色"),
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
    "You have %lld substances with colors from before. Move them to class colors, or keep them exactly as they are.": (
        "你有 %lld 种物质沿用着之前的颜色。可以将它们改为类别颜色，也可以原样保留。",
        "你有 %lld 種物質沿用著之前的顏色。可以將它們改為類別顏色，也可以原樣保留。",
    ),
    "Use Class Colors": ("使用类别颜色", "使用類別顏色"),
    "Keep My Colors": ("保留我的颜色", "保留我的顏色"),
    # The move to the new app identity: the legacy build's notice and the
    # successor's confirmation (LegacyHandoff).
    "Piru has moved": ("Piru 搬家了", "Piru 搬家了"),
    "Piru now lives in a new app. Install it on this device and the first time you open it, your journal, meds and settings come across on their own. Nothing here is deleted.": (
        "Piru 现在是一个新的 App。在这台设备上安装它，第一次打开时，你的日记、用药和设置会自动搬过去。这里的内容不会被删除。",
        "Piru 現在是一個新的 App。在這台裝置上安裝它，第一次打開時，你的日記、用藥和設定會自動搬過去。這裡的內容不會被刪除。",
    ),
    "Your journal has moved": ("你的日记已经搬走了", "你的日記已經搬走了"),
    "The new Piru app already has your journal. Open it there to keep logging.": (
        "新的 Piru App 已经有你的日记了。去那里继续记录吧。",
        "新的 Piru App 已經有你的日記了。去那裡繼續記錄吧。",
    ),
    "Open in TestFlight": ("在 TestFlight 中打开", "在 TestFlight 中開啟"),
    "Your journal came with you": ("你的日记跟着你过来了", "你的日記跟著你過來了"),
    "Everything from the old Piru app is here: your journal, meds and settings. Once you've looked it over, you can delete the old app.": (
        "旧版 Piru App 里的一切都在这里：你的日记、用药和设置。确认无误后，就可以删除旧 App 了。",
        "舊版 Piru App 裡的一切都在這裡：你的日記、用藥和設定。確認無誤後，就可以刪除舊 App 了。",
    ),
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
    "Optional. Leave them where they are to record nothing.": (
        "都是可选的。不动它们就等于什么都不记。",
        "都是可選的。不動它們就等於什麼都不記。",
    ),
    "Opens how this compares with your other days": (
        "打开它与你其他日子的对照",
        "打開它與你其他日子的對照",
    ),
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
    "A check-in asks whether a dose worked the way it usually does. After rating a few days, you can compare your answers by dose, time of day, weekday, and prior caffeine use.": (
        "状态确认会问这次剂量是不是像平时那样起效。评过几天的分后，你就可以按剂量、服用时段、星期几和之前是否摄入咖啡因来比较答案。",
        "狀態確認會問這次劑量是不是像平時那樣起效。評過幾天的分後，你就可以按劑量、服用時段、星期幾和之前是否攝取咖啡因來比較答案。",
    ),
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
    'Compare your "did it work?" answers': (
        "比较你的“起效了吗？”答案",
        "比較你的「起效了嗎？」答案",
    ),
    "Compare your dose ratings": (
        "比较你的剂量评分",
        "比較你的劑量評分",
    ),
    # Custom check-in schedule — the editor sheet, the offer banner, the menu.
    "Custom…": ("自定…", "自訂…"),
    "Pick my own times": ("自己挑选时间", "自己挑選時間"),
    "A quiet prompt at a few points in the session, each opening a timestamped note. Off unless you turn it on, and you pick the times.": (
        "在场次中的几个时间点上安静地提示一下，每次都会打开一条带时间戳的笔记。默认关闭，时间由你来定。",
        "在場次中的幾個時間點上安靜地提示一下，每次都會打開一條帶時間戳的筆記。預設關閉，時間由你來定。",
    ),
    "Check-in times": (
        "状态确认时间",
        "狀態確認時間",
    ),
    "After your latest dose": ("在你最近一次剂量之后", "在你最近一次劑量之後"),
    "No times yet. Add one below and the prompts start from your latest dose.": (
        "还没有设定时间。在下方添加一个，提示就会从你最近一次剂量开始计算。",
        "還沒有設定時間。在下方新增一個，提示就會從你最近一次劑量開始計算。",
    ),
    "Add a time": ("添加一个时间", "新增一個時間"),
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
    "A level only means something with its draw time: for cypionate and enanthate, measure midway between injections; for undecanoate, measure at trough, just before the next dose.": (
        "一个数值只有配上采血时间才有意义：环戊丙酸酯和庚酸酯在两次注射的中点测量；十一酸酯在谷值测量，即下一次给药之前。",
        "一個數值只有配上採血時間才有意義：環戊丙酸酯和庚酸酯在兩次注射的中點測量；十一酸酯在谷值測量，即下一次給藥之前。",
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
    "Levels vary a lot between people, so an uncalibrated curve is a starting point, not a reading. Retest after any change in dose, ester, interval, or site.": (
        "不同人之间水平差异很大，所以未校准的曲线是一个起点，不是一次读数。剂量、酯、间隔或注射部位有任何变化后都要重新检测。",
        "不同人之間水平差異很大，所以未校準的曲線是一個起點，不是一次讀數。劑量、酯、間隔或注射部位有任何變化後都要重新檢測。",
    ),
    "Log an injectable estradiol or testosterone ester to see your estimated hormone levels here.": (
        "记录一次可注射的雌二醇或睾酮酯，就能在这里看到你的激素水平估计。",
        "記錄一次可注射的雌二醇或睪固酮酯，就能在這裡看到你的荷爾蒙水平估計。",
    ),
    "Monitored alongside hematocrit on T. Your measured points, plotted.": (
        "用 T 期间与血细胞比容一同监测。这是你实测数据点的绘图。",
        "用 T 期間與血球容積比一同監測。這是你實測資料點的繪圖。",
    ),
    "Note the time since your last injection when you draw. A peak and a trough tell different stories, and the curve reads both against your dose times.": (
        "采血时记下距上次注射过了多久。峰值和谷值说的是两回事，曲线会把两者都对照你的给药时间来读。",
        "採血時記下距上次注射過了多久。峰值和谷值說的是兩回事，曲線會把兩者都對照你的給藥時間來讀。",
    ),
    "Shaded: the 300–1000 ng/dL male reference range (FDA label; Wang 2010). A reference, not a target.": (
        "阴影部分：300–1000 ng/dL 的男性参考范围（FDA 说明书；Wang 2010）。这是参考，不是目标。",
        "陰影部分：300–1000 ng/dL 的男性參考範圍（FDA 仿單；Wang 2010）。這是參考，不是目標。",
    ),
    "Testosterone (suppression)": ("睾酮（抑制）", "睪固酮（抑制）"),
    "Testosterone aromatizes to estradiol, so E2 often rises on T. The conversion is person-specific, so Piru plots your measured points rather than modeling it.": (
        "睾酮会芳香化为雌二醇，所以用 T 期间 E2 常会上升。这种转化因人而异，所以 Piru 绘制你的实测点，而不对其建模。",
        "睪固酮會芳香化為雌二醇，所以用 T 期間 E2 常會上升。這種轉化因人而異，所以 Piru 繪製你的實測點，而不對其建模。",
    ),
    "Testosterone ester curves are fit from label and primary-literature half-lives. There is no community PK simulator for them, so the band stays wide until your lab results calibrate the model.": (
        "睾酮酯曲线根据说明书和原始文献中的半衰期拟合而成。由于没有适用的社区药代动力学模拟器，在用你的化验结果校准模型前，误差带会较宽。",
        "睪固酮酯曲線根據藥品仿單和原始文獻中的半衰期擬合而成。由於沒有適用的社群藥物動力學模擬器，在用你的檢驗結果校準模型前，誤差帶會較寬。",
    ),
    "Testosterone raises red-cell production, so hematocrit is monitored on T (largest rise in the first year). These are your measured points, plotted, not a prediction.": (
        "睾酮会提高红细胞生成，所以用 T 期间要监测血细胞比容（第一年升幅最大）。这些是你实测点的绘图，不是预测。",
        "睪固酮會提高紅血球生成，所以用 T 期間要監測血球容積比（第一年升幅最大）。這些是你實測點的繪圖，不是預測。",
    ),
    "Your measured testosterone. On estradiol, T usually falls; Piru plots your points rather than modeling suppression.": (
        "你实测的睾酮。用雌二醇期间 T 通常会下降；Piru 绘制你的数据点，而不是对抑制建模。",
        "你實測的睪固酮。用雌二醇期間 T 通常會下降；Piru 繪製你的資料點，而不是對抑制建模。",
    ),
    # Curve milestones, the word-state glance, the late-dose sleep clause, and
    # the adherence surfaces.
    "around %@": ("约 %@", "約 %@"),
    "Coming up": (
        "上升中",
        "上升中",
    ),
    "Wearing off": ("消退中", "消退中"),
    "%@ active until ~%@": ("%@ 预计持续到约 %@", "%@ 預計持續到約 %@"),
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
    "Agonists at the 5-HT2A receptor. That single action reshapes perception, thought and the sense of self. The family splits by chemistry: phenethylamines, tryptamines, and the ergolines LSD belongs to.": (
        "5-HT2A 受体的激动剂。这一个作用便重塑了知觉、思维和自我感。这一族按化学结构分为苯乙胺类、色胺类，以及 LSD 所属的麦角灵类。",
        "5-HT2A 受體的促效劑。這一個作用便重塑了知覺、思維和自我感。這一族按化學結構分為苯乙胺類、色胺類，以及 LSD 所屬的麥角靈類。",
    ),
    "Block the NMDA glutamate receptor, uncoupling perception from the body that reports it. The effect scales sharply with dose, from analgesia through anesthesia.": (
        "阻断 NMDA 谷氨酸受体，使知觉与报告它的身体脱离。效应随剂量急剧变化，从镇痛直至麻醉。",
        "阻斷 NMDA 麩胺酸受體，使知覺與回報它的身體脫離。效應隨劑量急劇變化，從鎮痛直至麻醉。",
    ),
    "Act at the κ-opioid receptor rather than 5-HT2A, which is why the experience is nothing like a classical psychedelic: dysphoric, disorienting, and usually brief.": (
        "作用于 κ-阿片受体而非 5-HT2A，因此体验与经典迷幻剂截然不同：烦躁不安、方向迷失，且通常短暂。",
        "作用於 κ-鴉片受體而非 5-HT2A，因此體驗與經典迷幻劑截然不同：煩躁不安、方向迷失，且通常短暫。",
    ),
    "Block muscarinic acetylcholine receptors. Unlike psychedelics they produce true hallucinations, things that are not there and are not recognized as unreal, alongside amnesia and a narrow margin to toxicity.": (
        "阻断毒蕈碱型乙酰胆碱受体。与迷幻剂不同，它们产生真正的幻觉，即并不存在、且不被察觉为虚假的事物，并伴随健忘和狭窄的中毒安全边际。",
        "阻斷蕈毒鹼型乙醯膽鹼受體。與迷幻劑不同，它們產生真正的幻覺，即並不存在、且不被察覺為虛假的事物，並伴隨健忘和狹窄的中毒安全邊際。",
    ),
    "Agonists at the µ-opioid receptor: analgesia, warmth and sedation, and depressed breathing by the same mechanism. Tolerance to the first outpaces tolerance to the last, which is what makes the margin narrow.": (
        "μ-阿片受体的激动剂：镇痛、温暖与镇静，以及由同一机制导致的呼吸抑制。对前者的耐受快于对后者的耐受，这正是安全边际狭窄的原因。",
        "μ-鴉片受體的促效劑：鎮痛、溫暖與鎮靜，以及由同一機制導致的呼吸抑制。對前者的耐受快於對後者的耐受，這正是安全邊際狹窄的原因。",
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
    "Act at the CB1 receptor. The phytocannabinoids are partial agonists with a natural ceiling; the synthetic ones are full agonists without it, which is the whole of the difference in risk.": (
        "作用于 CB1 受体。植物大麻素是有天然上限的部分激动剂；合成大麻素则是没有上限的完全激动剂，风险的差异全在于此。",
        "作用於 CB1 受體。植物大麻素是有天然上限的部分促效劑；合成大麻素則是沒有上限的完全促效劑，風險的差異全在於此。",
    ),
    "A functional grouping rather than a mechanistic one: compounds taken for cognition, with radically different pharmacology and, mostly, thin human evidence.": (
        "这是按功能而非机制划分的一类：为改善认知而服用的化合物，药理各不相同，且大多缺乏充分的人体证据。",
        "這是按功能而非機制劃分的一類：為改善認知而服用的化合物，藥理各不相同，且大多缺乏充分的人體證據。",
    ),
    "Positive allosteric modulators of the AMPA glutamate receptor. The high-impact ones carry convulsant liability; the low-impact ones are safer and weaker.": (
        "AMPA 谷氨酸受体的正向别构调节剂。作用强的有致惊厥风险；作用弱的更安全，也更弱。",
        "AMPA 麩胺酸受體的正向異位調節劑。作用強的有致驚厥風險；作用弱的更安全，也更弱。",
    ),
    "Promote wakefulness without the dopaminergic surge of a classical stimulant. Mechanism is still argued over; the effect is alertness without much euphoria.": (
        "在没有经典兴奋剂那种多巴胺激增的情况下促进清醒。机制仍有争议；效果是警觉，而少有欣快。",
        "在沒有經典興奮劑那種多巴胺激增的情況下促進清醒。機制仍有爭議；效果是警覺，而少有欣快。",
    ),
    "Slow central nervous system activity, mostly through GABA. Their doses add up with each other in a way that is easy to underestimate.": (
        "减缓中枢神经系统活动，主要通过 GABA。它们的剂量彼此叠加，其程度容易被低估。",
        "減緩中樞神經系統活動，主要透過 GABA。它們的劑量彼此疊加，其程度容易被低估。",
    ),
    "Block the orexin receptors that hold wakefulness in place, rather than enhancing GABA. They add next-day sedation with other depressants but not brainstem respiratory depression.": (
        "阻断维持清醒的食欲素受体，而非增强 GABA。与其他抑制剂同用会叠加次日镇静，但不会导致脑干性呼吸抑制。",
        "阻斷維持清醒的食慾素受體，而非增強 GABA。與其他抑制劑同用會疊加次日鎮靜，但不會導致腦幹性呼吸抑制。",
    ),
    "Raise serotonin, noradrenaline or dopamine signalling over weeks rather than hours. The class matters here mostly for what it blocks or stacks with.": (
        "在数周而非数小时内提升血清素、去甲肾上腺素或多巴胺信号。这一类在此主要因其阻断或叠加的对象而重要。",
        "在數週而非數小時內提升血清素、正腎上腺素或多巴胺訊號。這一類在此主要因其阻斷或疊加的對象而重要。",
    ),
    "Block dopamine D2 receptors, and usually several serotonin receptors alongside. Sedating, and a common blunting agent for other substances.": (
        "阻断多巴胺 D2 受体，通常同时阻断数种血清素受体。具镇静作用，也是常见的钝化其他物质效果的药物。",
        "阻斷多巴胺 D2 受體，通常同時阻斷數種血清素受體。具鎮靜作用，也是常見的鈍化其他物質效果的藥物。",
    ),
    "Block histamine H1 receptors. The first-generation ones cross into the brain and are strongly anticholinergic, which is why they sedate and, in quantity, deliriate.": (
        "阻断组胺 H1 受体。第一代药物能进入大脑且抗胆碱能作用强，因此会镇静，而大剂量下会致谵妄。",
        "阻斷組織胺 H1 受體。第一代藥物能進入大腦且抗膽鹼能作用強，因此會鎮靜，而大劑量下會致譫妄。",
    ),
    "Vitamins, minerals, amino acids and plant preparations. Pharmacologically a mixed bag, and the place where interactions are most often assumed to be absent.": (
        "维生素、矿物质、氨基酸和植物制剂。药理上参差不齐，也是人们最常想当然地以为不存在相互作用的一类。",
        "維生素、礦物質、胺基酸和植物製劑。藥理上參差不齊，也是人們最常想當然地以為不存在交互作用的一類。",
    ),
    "Short chains of amino acids acting at hormone or growth-factor receptors. Almost all are injected, and almost none have long-term human data.": (
        "作用于激素或生长因子受体的短链氨基酸。几乎全为注射给药，也几乎都没有长期人体数据。",
        "作用於荷爾蒙或生長因子受體的短鏈胺基酸。幾乎全為注射給藥，也幾乎都沒有長期人體資料。",
    ),
    "Damp excessive neuronal firing, by sodium-channel block, GABA enhancement or SV2A binding depending on the drug.": (
        "抑制过度的神经元放电，视药物不同，通过阻断钠通道、增强 GABA 或结合 SV2A 实现。",
        "抑制過度的神經元放電，視藥物不同，透過阻斷鈉通道、增強 GABA 或結合 SV2A 實現。",
    ),
    # Skins (Settings → Appearance)
    "Piru": ("Piru", "Piru"),
    "Soft pink, hot pink, liquid glass": ("柔粉、亮粉、液态玻璃", "柔粉、亮粉、液態玻璃"),
    "ely.pink": ("ely.pink", "ely.pink"),
    "Night and pink, stickers and pixels": ("夜色与粉色，贴纸与像素", "夜色與粉色，貼紙與像素"),
    "Tsuki": ("Tsuki", "Tsuki"),
    "Deep purple night, a sleeping moon": ("深紫夜色，一轮睡着的月亮", "深紫夜色，一輪睡著的月亮"),
    "Starfield": ("星野", "星野"),
    "Steel blue and gold under a thousand stars": ("千星之下的钢蓝与金", "千星之下的鋼藍與金"),
    "Jellyfish": ("水母", "水母"),
    "Deep water, bioluminescence, jellyfish": ("深水、生物荧光、水母", "深水、生物螢光、水母"),
    "Graphite": ("石墨", "石墨"),
    "Neutral grays, nothing moving": ("中性灰，静止不动", "中性灰，靜止不動"),
    "Linen": ("亚麻", "亞麻"),
    "Warm paper and charcoal, quiet": ("暖纸与炭色，安静", "暖紙與炭色，安靜"),
    "Slate": ("板岩", "板岩"),
    "Cool blue-gray, quiet": ("冷蓝灰，安静", "冷藍灰，安靜"),
    "Paper Garden": ("纸庭", "紙庭"),
    "Washi, raked sand, sakura": ("和纸、枯山水、樱花", "和紙、枯山水、櫻花"),
    # The skin's picker name is Aurora; the case and raw value stay `hotaru`.
    "Aurora": ("极光", "極光"),
    "Fireflies over a dark meadow": ("暗色草原上的萤火虫", "暗色草原上的螢火蟲"),
    "Yuki": ("Yuki", "Yuki"),
    "Periwinkle, snow and frost": ("长春花蓝、雪与霜", "長春花藍、雪與霜"),
    "Hebi Arcade": ("Hebi 街机", "Hebi 街機"),
    "Neon City on a CRT": ("CRT 上的霓虹城", "CRT 上的霓虹城"),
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
    "Any word grows its own pattern, and the same word always grows the same one.": (
        "任何词语都会长出自己的图案，同一个词总是长出同一个图案。",
        "任何詞語都會長出自己的圖案，同一個詞總是長出同一個圖案。",
    ),
    "Selenia": ("Selenia", "Selenia"),
    "Engraved gold, a plum night, a turning wheel": (
        "镌刻的金色、梅紫夜空、缓缓旋转的星盘",
        "鐫刻的金色、梅紫夜空、緩緩旋轉的星盤",
    ),
    # Named for what they evoke in Chinese rather than transliterated:
    # 纸醉金迷 is the idiom for lavish gilded decadence, 雷鬼 is reggae.
    "Gatsby": ("纸醉金迷", "紙醉金迷"),
    "Irie": ("雷鬼", "雷鬼"),
    "Black lacquer, gold leaf, a city after dark": (
        "黑漆、金箔、入夜的城市",
        "黑漆、金箔、入夜的城市",
    ),
    "Emerald velvet, gold foil, red, gold and green": (
        "祖母绿丝绒、金箔、红金绿",
        "祖母綠絲絨、金箔、紅金綠",
    ),
    "A night sky, five suits, fireworks": ("夜空、五种花色、烟花", "夜空、五種花色、煙火"),
    "Kumo": ("Kumo", "Kumo"),
    "A sky that follows the day": ("随一天变化的天空", "隨一天變化的天空"),
    "dose.wiki": ("dose.wiki", "dose.wiki"),
    "Plum and fuchsia, from the open encyclopedia": (
        "梅紫与紫红，来自开放百科",
        "梅紫與紫紅，來自開放百科",
    ),
    "In partnership with dose.wiki ↗": ("与 dose.wiki 合作 ↗", "與 dose.wiki 合作 ↗"),
    "A skin changes the app's colors, cards, and type. Your substance colors, the timeline, and every chart stay as they are.": (
        "皮肤会改变应用的颜色、卡片和字体。你的物质颜色、时间轴和所有图表都保持原样。",
        "皮膚會改變應用程式的顏色、卡片和字體。你的物質顏色、時間軸和所有圖表都保持原樣。",
    ),
    "Follow System": ("跟随系统", "跟隨系統"),
    "Light Mode": ("浅色模式", "淺色模式"),
    "Dark Mode": ("深色模式", "深色模式"),
    "Decorations": ("装饰", "裝飾"),
    "Stars, hearts, and stickers behind everything. Off automatically with Reduce Motion.": (
        "背后的星星、爱心和贴纸。开启“减弱动态效果”时会自动关闭。",
        "背後的星星、愛心和貼紙。開啟「減少動態效果」時會自動關閉。",
    ),
    "Every skin has a light and a dark side. Follow System switches with iOS.": (
        "每个皮肤都有浅色和深色两面。跟随系统会随 iOS 切换。",
        "每個皮膚都有淺色和深色兩面。跟隨系統會隨 iOS 切換。",
    ),
    # Quick-log Edit sheet
    "New Drink…": ("新增饮品…", "新增飲品…"),
    "Add Favorite…": ("添加收藏…", "新增收藏…"),
    "Add Favorite": ("添加收藏", "新增收藏"),
    "Add Preset…": ("添加预设…", "新增預設…"),
    "Star a substance to keep it in your quick-log favorites.": (
        "给物质加星，即可保留在快捷记录的收藏中。",
        "為物質加星，即可保留在快捷記錄的收藏中。",
    ),
    # Brand picker IR/XR grouping
    "Unbranded": ("无品牌", "無品牌"),
    "Immediate-release": ("速释", "速釋"),
    # Branded formulations section on substance detail
    "Branded formulations": ("品牌制剂", "品牌製劑"),
    "Substance default": ("物质默认", "物質預設"),
    "Doses stay the substance's own. Only the duration curve changes.": (
        "剂量仍为该物质本身的剂量。只有作用时长曲线会改变。",
        "劑量仍為該物質本身的劑量。只有作用時長曲線會改變。",
    ),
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
    "The level in your body today, if any. First dose today.": (
        "今天体内已有的水平（如有）。第一剂在今天。",
        "今天體內已有的水平（如有）。第一劑在今天。",
    ),
    "An injected ester releases slowly from the oil depot, splits into the free hormone, and clears. The curve models that from your doses.": (
        "注射的酯从油性储库缓慢释放，分解为游离激素，再被清除。曲线据你的剂量模拟这一过程。",
        "注射的酯從油性儲庫緩慢釋放，分解為游離荷爾蒙，再被清除。曲線依你的劑量模擬這一過程。",
    ),
    "No injectable ester data in this build.": (
        "此版本没有注射用酯数据。",
        "此版本沒有注射用酯資料。",
    ),
    "Lab calibration": ("化验校准", "化驗校準"),
    "Add a blood test to fit the curve to you. The band narrows.": (
        "添加一次验血，让曲线贴合你。范围带会收窄。",
        "新增一次驗血，讓曲線貼合你。範圍帶會收窄。",
    ),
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
    "Adjust if you run higher or lower than average. A blood test replaces this with a fit.": (
        "若你的水平高于或低于平均，可在此调整。验血后将由拟合取代。",
        "若你的水平高於或低於平均，可在此調整。驗血後將由擬合取代。",
    ),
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
    "Older studies used radioimmunoassay; modern LC-MS/MS reads lower. Calibrating to your own results absorbs the difference.": (
        "早期研究使用放射免疫法，现代 LC-MS/MS 读数偏低。按你的结果校准可消除差异。",
        "早期研究使用放射免疫法，現代 LC-MS/MS 讀數偏低。按你的結果校準可消除差異。",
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
    "Alcohol dehydrogenase saturates at about one drink, so clearance runs at a fixed rate and each extra drink stacks on the last. Chronic heavy drinking speeds clearance somewhat (CYP2E1 induction); the ALDH2 “flush” variant slows acetaldehyde clearance.": (
        "乙醇脱氢酶在约一杯酒时饱和，此后以固定速率清除，每多一杯都叠加在上一杯之上。长期大量饮酒会略微加快清除（CYP2E1 诱导）；ALDH2“脸红”变异会减慢乙醛清除。",
        "乙醇脫氫酶在約一杯酒時飽和，此後以固定速率清除，每多一杯都疊加在上一杯之上。長期大量飲酒會略微加快清除（CYP2E1 誘導）；ALDH2「臉紅」變異會減慢乙醛清除。",
    ),
    "Alerts": ("提醒", "提醒"),
    "An existing iCloud backup was found": ("发现已有的 iCloud 备份", "發現已有的 iCloud 備份"),
    "An existing iCloud backup was found. Merge it with your current data to restore it, or remove it to start fresh.": (
        "发现已有的 iCloud 备份。与当前数据合并以恢复，或删除它重新开始。",
        "發現已有的 iCloud 備份。與目前資料合併以還原，或刪除它重新開始。",
    ),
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
    'Cocaethylene adds extra strain on the heart and liver beyond cocaine alone, so this combination is harder on your body. (The widely-repeated "18–25× sudden death" figure is not supported by the evidence, but the added cardiac and liver strain is real.)': (
        "可卡乙烯对心脏和肝脏的负担超过单用可卡因，因此这一组合对身体负担更重。（广为流传的“猝死风险 18–25 倍”没有证据支持，但额外的心脏与肝脏负担是真实的。）",
        "古柯乙烯對心臟和肝臟的負擔超過單用古柯鹼，因此這一組合對身體負擔更重。（廣為流傳的「猝死風險 18–25 倍」沒有證據支持，但額外的心臟與肝臟負擔是真實的。）",
    ),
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
    "Copies set aside automatically (after an upgrade hiccup) or before a restore appear here, ready to restore.": (
        "自动保存的副本（升级出错后）或恢复前的副本会显示在这里，可随时恢复。",
        "自動儲存的副本（升級出錯後）或還原前的副本會顯示在這裡，可隨時還原。",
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
    "Faint": ("微弱", "微弱"),
    "Favorites, colors, units, and the substances you added.": (
        "收藏、颜色、单位和你添加的物质。",
        "收藏、顏色、單位和你新增的物質。",
    ),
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
    "Grouped under Supplements, off the timeline graphs. Reminders are silent.": (
        "归入补充剂，不显示在时间线图表上。提醒为静音。",
        "歸入補充劑，不顯示在時間線圖表上。提醒為靜音。",
    ),
    "How much of a dose becomes its active form is partly genetic. The same dose can produce noticeably more effect in some people than in others.": (
        "一剂中有多少转化为活性形式部分取决于基因。同样的剂量在某些人身上效应明显更强。",
        "一劑中有多少轉化為活性形式部分取決於基因。同樣的劑量在某些人身上效應明顯更強。",
    ),
    "In your body": ("体内", "體內"),
    "Injection": ("注射", "注射"),
    "Intensity spectrum": ("强度谱", "強度譜"),
    "Keep Order": ("保持顺序", "保持順序"),
    "Load": ("负荷", "負荷"),
    "Low Stock": ("库存不足", "庫存不足"),
    "Measure": ("测量", "測量"),
    "Merge Backup": ("合并备份", "合併備份"),
    "Methylphenidate and alcohol together form ethylphenidate, an active stimulant your body makes only while both are present. It leans more on dopamine and lingers a little longer than methylphenidate, so the stimulant effect is drawn out.": (
        "哌甲酯与酒精同用会生成乙苯哌酯，一种只在两者同时存在时体内才产生的活性兴奋剂。它更偏向多巴胺，且比哌甲酯稍持久，因此兴奋效应被拉长。",
        "哌甲酯與酒精同用會生成乙苯哌酯，一種只在兩者同時存在時體內才產生的活性興奮劑。它更偏向多巴胺，且比哌甲酯稍持久，因此興奮效應被拉長。",
    ),
    "Mild": ("轻微", "輕微"),
    "Model a fixed dose schedule's plateau": (
        "模拟固定给药方案的平台期",
        "模擬固定給藥方案的平台期",
    ),
    "MOST REPORTED AT THIS DOSE": ("此剂量下最常报告", "此劑量下最常報告"),
    "Never marked missed. A daily limit feeds the cumulative dose warnings.": (
        "不会标记为漏服。每日上限用于累计剂量警告。",
        "不會標記為漏服。每日上限用於累計劑量警告。",
    ),
    "Notifications are turned off in Settings. Alerts below can't be delivered until they're allowed again.": (
        "通知已在“设置”中关闭。重新允许前，以下提醒无法送达。",
        "通知已在「設定」中關閉。重新允許前，以下提醒無法送達。",
    ),
    "Nudges and re-asks stay silent during quiet hours. Scheduled reminders and safety warnings still come through.": (
        "静音时段内不会推送提示和再次询问。定时提醒和安全警告仍会送达。",
        "靜音時段內不會推送提示和再次詢問。定時提醒和安全警告仍會送達。",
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
    "Piru asks the system once. You choose exactly what it sends below.": (
        "Piru 只向系统请求一次。要发送哪些内容，由你在下方逐项决定。",
        "Piru 只向系統請求一次。要傳送哪些內容，由你在下方逐項決定。",
    ),
    "Population-average half-lives in a one-compartment model.": (
        "单室模型中的群体平均半衰期。",
        "單室模型中的群體平均半衰期。",
    ),
    "Projected Steady State": ("预计稳态", "預計穩態"),
    "Psychedelics": (
        "迷幻剂",
        "迷幻劑",
    ),
    "Pull": ("拉动", "拉動"),
    "Raise dopamine and noradrenaline signaling, which raises drive, attention and wakefulness, and heart rate and temperature with them. They differ mostly in how they do it: releasing the neurotransmitter, or blocking its reuptake.": (
        "增强多巴胺和去甲肾上腺素信号，从而提升动力、注意力和清醒度，心率和体温也随之升高。它们的差异主要在于方式：促进神经递质释放，或阻断其再摄取。",
        "增強多巴胺和正腎上腺素訊號，從而提升動力、注意力和清醒度，心率和體溫也隨之升高。它們的差異主要在於方式：促進神經傳導物質釋放，或阻斷其再攝取。",
    ),
    "Range": ("范围", "範圍"),
    "Read experience reports on FreeODWiki": (
        "在 FreeODWiki 阅读体验报告",
        "在 FreeODWiki 閱讀體驗報告",
    ),
    "Reduced effect (~%@)": ("效应减弱（约 %@）", "效應減弱（約 %@）"),
    "Reference high": ("参考上限", "參考上限"),
    "Reference low": ("参考下限", "參考下限"),
    "Relative to your recent baseline": ("相对于你近期的基线", "相對於你近期的基線"),
    "Remove Backup?": ("删除备份？", "刪除備份？"),
    "Remove Existing Backup": ("删除已有备份", "刪除已有備份"),
    "Restore from Backup": ("从备份恢复", "從備份還原"),
    "Restoring…": ("正在恢复…", "正在還原…"),
    "Save it as a screenshot, a PDF report, or a Markdown summary.": (
        "保存为截图、PDF 报告或 Markdown 摘要。",
        "儲存為截圖、PDF 報告或 Markdown 摘要。",
    ),
    "Sealed with AES-256-GCM. Tampering is detected and refused.": (
        "以 AES-256-GCM 加密封存。篡改会被检测并拒绝。",
        "以 AES-256-GCM 加密封存。竄改會被偵測並拒絕。",
    ),
    "Sedatives": ("镇静剂", "鎮靜劑"),
    "Serotonin releasers": ("血清素释放剂", "血清素釋放劑"),
    "Share Substance": ("分享物质", "分享物質"),
    "Share this session": (
        "分享本场",
        "分享本場",
    ),
    "Slide to move, pinch to zoom, and hold to inspect a moment.": (
        "滑动移动，捏合缩放，长按查看某一时刻。",
        "滑動移動，捏合縮放，長按查看某一時刻。",
    ),
    "Social": ("社交", "社交"),
    "Substance Info": ("物质信息", "物質資訊"),
    "Swipe up or down to change the dose": ("上下滑动调整剂量", "上下滑動調整劑量"),
    "Tap to view": ("轻点查看", "點一下查看"),
    "The existing iCloud backup will be permanently deleted. This cannot be undone.": (
        "已有的 iCloud 备份将被永久删除。此操作无法撤销。",
        "已有的 iCloud 備份將被永久刪除。此操作無法復原。",
    ),
    "The intestinal carrier (system-L / LAT1) saturates, so the fraction absorbed falls from ~60% at 900 mg/day to ~27% at 4800 mg/day.": (
        "肠道转运体（system-L / LAT1）会饱和，吸收比例从 900 mg/天时的约 60% 降至 4800 mg/天时的约 27%。",
        "腸道轉運體（system-L / LAT1）會飽和，吸收比例從 900 mg/天時的約 60% 降至 4800 mg/天時的約 27%。",
    ),
    "The mix adds cardiovascular strain beyond either alone, and the ethylphenidate it forms outlasts the methylphenidate itself, so the load on your heart is stretched out rather than added up.": (
        "这一组合对心血管的负担超过单用任一者，且生成的乙苯哌酯比哌甲酯本身更持久，因此心脏负荷被拉长而非简单叠加。",
        "這一組合對心血管的負擔超過單用任一者，且生成的乙苯哌酯比哌甲酯本身更持久，因此心臟負荷被拉長而非簡單疊加。",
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
    "Warm": ("温暖", "溫暖"),
    "We found an existing backup in your iCloud. Pick up where you left off, or start fresh.": (
        "在你的 iCloud 中发现已有备份。接着上次继续，或重新开始。",
        "在你的 iCloud 中發現已有備份。接著上次繼續，或重新開始。",
    ),
    "Where each regularly dosed substance settles, based on your log's cadence": (
        "根据你的记录节奏，每种规律服用的物质将稳定在何处",
        "根據你的記錄節奏，每種規律服用的物質將穩定在何處",
    ),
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
    "Notes live here": ("笔记在这里", "筆記在這裡"),
    "Notes, check-ins and splitting live under this menu.": (
        "笔记、状态确认和拆分都在这个菜单里。",
        "筆記、狀態確認和拆分都在這個選單裡。",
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
    '"How is it going?" at set points in a session, each opening a timestamped note. Off unless you turn it on, for one session or for every session.': (
        "在场次中的几个时点提示“现在感觉如何？”，每次打开一条带时间戳的笔记。默认关闭，可为单个场次或所有场次开启。",
        "在場次中的幾個時點提示「現在感覺如何？」，每次開啟一則帶時間戳的筆記。預設關閉，可為單一場次或所有場次開啟。",
    ),
    "Check In on Every Session": ("每个场次都确认状态", "每個場次都確認狀態"),
    "A session starts its check-ins as soon as you log a dose with a course to report on. The times follow what you took and move when you take more. Change or stop them from the session's menu.": (
        "只要记录了一个有过程可记录的剂量，场次就会自动开始状态确认。时间点依据你服用的内容，再次服用时会往后移。可在场次菜单中更改或停止。",
        "只要記錄了一個有過程可記錄的劑量，場次就會自動開始狀態確認。時間點依據你服用的內容，再次服用時會往後移。可在場次選單中更改或停止。",
    ),
    "%lld notes": ("%lld 条笔记", "%lld 則筆記"),
    "1 note": ("1 条笔记", "1 則筆記"),
    "A rare, transcendental peak state: serene, all-encompassing, and outside the ordinary scale.": (
        "罕见的超越性巅峰状态：宁静、包容一切，超出常规量表。",
        "罕見的超越性巔峰狀態：寧靜、包容一切，超出常規量表。",
    ),
    "About the Shulgin scale": ("关于舒尔金量表", "關於舒爾金量表"),
    "Add Summary": ("添加总结", "新增總結"),
    "Add a note to your session: what you notice, at this moment.": (
        "为这场添加一条笔记：此刻你注意到了什么。",
        "為這場新增一則筆記：此刻你注意到了什麼。",
    ),
    "Check in as it unfolds?": (
        "要在过程中确认一下自己的状态吗？",
        "要在過程中確認一下自己的狀態嗎？",
    ),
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
    "Full effect; the experience is the thing, ordinary activity set aside.": (
        "完全的效应；体验本身就是一切，日常活动被搁置。",
        "完全的效應；體驗本身就是一切，日常活動被擱置。",
    ),
    "How is it going?": ("现在感觉如何？", "現在感覺如何？"),
    "How was it, overall?": ("整体感觉如何？", "整體感覺如何？"),
    "Markdown, notes with T+ offsets": (
        "Markdown，带 T+ 偏移的笔记",
        "Markdown，帶 T+ 偏移的筆記",
    ),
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
    "Shulgin scale": ("舒尔金量表", "舒爾金量表"),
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
    "Unmistakable effect and duration; ordinary activity possible but disinclined.": (
        "效应和持续时间清晰无误；可进行日常活动但不太想做。",
        "效應和持續時間清晰無誤；可進行日常活動但不太想做。",
    ),
    "What do you notice?": ("你注意到了什么？", "你注意到了什麼？"),
    "Use shared effect descriptors to record what you noticed and find it later.": (
        "用统一的效应描述词记录你的感受，方便之后查找。",
        "用統一的效應描述詞記錄你的感受，方便之後尋找。",
    ),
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
    "Stage a Substance": ("预置物质", "預置物質"),
    "Text": ("文本", "文字"),
    "The first label that applies is shown. When none does, the dock shows “—”.": (
        "显示第一个适用的标签；都不适用时显示“——”。",
        "顯示第一個適用的標籤；都不適用時顯示「——」。",
    ),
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
    "Up to four tabs, plus Search.": ("最多四个标签页，另加搜索。", "最多四個分頁，另加搜尋。"),
    "The tab bar is full. Remove a tab to add another.": (
        "标签栏已满。移除一个标签页后才能添加。",
        "分頁列已滿。移除一個分頁後才能新增。",
    ),
    "At least one tab besides Search stays in the bar.": (
        "除搜索外，标签栏至少保留一个标签页。",
        "除搜尋外，分頁列至少保留一個分頁。",
    ),
    "Search always sits at the end of the tab bar.": (
        "搜索始终位于标签栏末端。",
        "搜尋一律位於分頁列末端。",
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
    "Barcodes are matched offline against the US and French registries the app ships with. Anything else resolves by name.": (
        "条码离线匹配 App 内置的美国和法国药品登记数据；其他情况按名称解析。",
        "條碼離線比對 App 內建的美國和法國藥品登記資料；其他情況按名稱解析。",
    ),
    "Brand": ("品牌", "品牌"),
    "Capsule": ("胶囊", "膠囊"),
    "Identify": ("识别", "識別"),
    "Identify a Box": ("识别药盒", "識別藥盒"),
    "In the library": ("在资料库中", "在資料庫中"),
    "Liquid": ("液体", "液體"),
    "Log This": ("记录此项", "記錄此項"),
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
    "Point at any medication box to see what's inside it": (
        "对准任意药盒，查看里面是什么",
        "對準任意藥盒，查看裡面是什麼",
    ),
    "Point at the box: name, strength, barcode": (
        "对准药盒：名称、规格、条码",
        "對準藥盒：名稱、規格、條碼",
    ),
    "Point the camera at a medication box (the brand, the printed name, or the barcode) and Piru opens what it knows about the substance inside: the pharmacology, the doses on record, the interactions.": (
        "把相机对准药盒（品牌、印刷名称或条码），Piru 会打开它对其中物质的了解：药理、已记录的剂量、相互作用。",
        "把相機對準藥盒（品牌、印刷名稱或條碼），Piru 會開啟它對其中物質的了解：藥理、已記錄的劑量、交互作用。",
    ),
    "Read from the box": ("从药盒读取", "從藥盒讀取"),
    "Scan Another": ("再扫一个", "再掃一個"),
    "Scan a Box": ("扫描药盒", "掃描藥盒"),
    "Scan a box": ("扫描药盒", "掃描藥盒"),
    "Scanning isn't available on this device.": ("此设备不支持扫描。", "此裝置不支援掃描。"),
    "Search PubChem": ("搜索 PubChem", "搜尋 PubChem"),
    "Search Wikipedia": ("搜索维基百科", "搜尋維基百科"),
    "Tablet": ("片剂", "錠劑"),
    "What is this box?": ("这是什么药盒？", "這是什麼藥盒？"),
    "confident": ("确定", "確定"),
    "probable": ("可能", "可能"),
    "unrecognized": ("未识别", "未識別"),
    # Settings hints, daily progress, colors, plot labels
    "Backups, export & import are under Tools › Data & Backup; preferences are under Settings.": (
        "备份、导出与导入在“工具 › 数据与备份”；偏好设置在“设置”。",
        "備份、匯出與匯入在「工具 › 資料與備份」；偏好設定在「設定」。",
    ),
    "· %lld of %lld": ("· 已服 %1$lld / %2$lld", "· 已服 %1$lld / %2$lld"),
    "%lld of %lld logged today": ("今天已记录 %1$lld / %2$lld", "今天已記錄 %1$lld / %2$lld"),
    "Colors": ("颜色", "顏色"),
    "A color for every substance you log": (
        "为你记录的每种物质配一个颜色",
        "為你記錄的每種物質配一個顏色",
    ),
    "Export, import, and encrypted backups": ("导出、导入与加密备份", "匯出、匯入與加密備份"),
    "Which source wins when they disagree.": (
        "来源冲突时以哪个为准。",
        "來源衝突時以哪個為準。",
    ),
    "Tap a dot to name it": ("点一下圆点显示名称", "點一下圓點顯示名稱"),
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
    "Children": ("儿童", "兒童"),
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
    "Benzodiazepines ≈ %@ mg diazepam-eq/day": (
        "苯二氮䓬类 ≈ %@ mg 地西泮当量/天",
        "苯二氮平類 ≈ %@ mg 地西泮當量/天",
    ),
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
    "In your body over time": ("体内留存变化", "體內留存變化"),
    "Nothing to Model": ("暂无可建模数据", "暫無可建模資料"),
    "None of the chosen substances have a modeled curve in this range": (
        "所选物质在此范围内都没有可建模的曲线",
        "所選物質在此範圍內都沒有可建模的曲線",
    ),
    "None of your logged substances in this range have a modeled elimination curve.": (
        "此范围内记录的物质都没有可建模的消除曲线。",
        "此範圍內記錄的物質都沒有可建模的消除曲線。",
    ),
    "A model estimate, not a measurement. What's in your body and what you feel don't always line up.": (
        "模型估算，非实测。体内留存与体感并不总是一致。",
        "模型估算，非實測。體內留存與體感並不總是一致。",
    ),
    "Nothing in your body at this time": ("此刻体内没有留存", "此刻體內沒有留存"),
    "When and how much you log": ("你在何时、记录了多少", "你在何時、記錄了多少"),
    "How body-load has moved over time": ("体内留存随时间的变化", "體內留存隨時間的變化"),
    "Receptor load over time": ("受体负荷变化", "受體負荷變化"),
    "Receptor Load": ("受体负荷", "受體負荷"),
    "How hard each mechanism has been driven over time": (
        "各机制随时间被驱动的程度",
        "各機制隨時間被驅動的程度",
    ),
    "None of your logged substances in this range drive a modeled mechanism.": (
        "此范围内记录的物质都不驱动任何可建模的机制。",
        "此範圍內記錄的物質都不驅動任何可建模的機制。",
    ),
    "Nothing driven at this time": ("此刻没有被驱动的机制", "此刻沒有被驅動的機制"),
    "Toggles this mechanism's line": ("切换该机制的曲线", "切換該機制的曲線"),
    "Steady state": ("稳态", "穩態"),
    "Where a regular dose settles, from your own cadence": (
        "按你自己的节奏，规律剂量最终稳定在何处",
        "按你自己的節奏，規律劑量最終穩定在何處",
    ),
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
    "Dose each time": ("每次剂量", "每次劑量"),
    "Taken every": ("用药间隔", "用藥間隔"),
    "Every 4 hours": ("每 4 小时", "每 4 小時"),
    "Every 6 hours": ("每 6 小时", "每 6 小時"),
    "Every 8 hours": ("每 8 小时", "每 8 小時"),
    "Every 12 hours": ("每 12 小时", "每 12 小時"),
    "Once daily": ("每天一次", "每天一次"),
    "Twice daily": ("每天两次", "每天兩次"),
    "Steady state by": ("达到稳态", "達到穩態"),
    "fully settled in %@": (
        "%@ 后完全稳定",
        "%@ 後完全穩定",
    ),
    "Accumulation": ("蓄积", "蓄積"),
    "at the peak, vs. one dose": ("峰值时，相对于单次剂量", "峰值時，相對於單次劑量"),
    "Plateau range": ("平台范围", "平台範圍"),
    "%@ · trough to peak": ("%@ · 谷值到峰值", "%@ · 谷值到峰值"),
    "Fluctuation": ("波动", "波動"),
    "smooth": ("平稳", "平穩"),
    "moderate swing": ("中等波动", "中等波動"),
    "spiky": ("起伏大", "起伏大"),
    "days": ("天", "天"),
    "Climbs from one dose to a steady-state range of %@ to %@ %@, reached in about %lld days": (
        "从单次剂量上升到 %@ 到 %@ %@ 的稳态范围，约 %lld 天达到",
        "從單次劑量上升到 %@ 到 %@ %@ 的穩態範圍，約 %lld 天達到",
    ),
    "Taking this daily? See where the level settles": (
        "每天服用？看看会稳定在何处",
        "每天服用？看看會穩定在何處",
    ),
    # ---- Benzo effect ladder + occupancy / withdrawal ----
    "%lld days": ("%lld 天", "%lld 天"),
    "Muscle relaxation": ("肌肉松弛", "肌肉鬆弛"),
    "Coordination": ("协调", "協調"),
    "About %lld%% of your recent peak GABA-A load right now, summed across everything active.": (
        "当前 GABA-A 负荷约为近期峰值的 %lld%%，已合并计入所有仍在起效的物质。",
        "目前 GABA-A 負荷約為近期峰值的 %lld%%，已合併計入所有仍在起效的物質。",
    ),
    "GABA-A receptor load over time": (
        "随时间变化的 GABA-A 受体负荷",
        "隨時間變化的 GABA-A 受體負荷",
    ),
    "Effect-selective tolerance": ("效应选择性耐受", "效應選擇性耐受"),
    "Some effects fade, others don't": ("有些效应会减弱，有些不会", "有些效應會減弱，有些不會"),
    "For most drugs every effect tolerizes together. Benzodiazepines are the exception: sedation fades almost completely in about two weeks, while the anxiety relief, memory impairment and loss of coordination barely change. That's why the benzodiazepine card shows an effect ladder instead of one bar.": (
        "对大多数药物来说，所有效应会一起产生耐受。苯二氮䓬是个例外：镇静作用大约在两周内几乎完全减弱，而抗焦虑、记忆损害和协调能力下降却几乎不变。这就是为什么苯二氮䓬卡片显示的是效应阶梯，而不是单一条形。",
        "對大多數藥物來說，所有效應會一起產生耐受。苯二氮平是個例外：鎮靜作用大約在兩週內幾乎完全減弱，而抗焦慮、記憶損害和協調能力下降卻幾乎不變。這就是為什麼苯二氮平卡片顯示的是效應階梯，而不是單一條形。",
    ),
    "Why: the receptor comes in subtypes": (
        "原因：受体分为多种亚型",
        "原因：受體分為多種亞型",
    ),
    "GABA-A is built from several α-subtypes that adapt at different rates. α1 carries sedation and desensitizes (it uncouples, then the receptors are pulled from the synapse); α5 is required for that sedative tolerance to develop at all; α2 and α3, which carry the anxiety relief, don't adapt. So the dose that no longer makes you sleepy impairs your memory and coordination exactly as much as it did on day one, which is how tolerance quietly drives the dose up.": (
        "GABA-A 由多种 α 亚型构成，它们以不同的速度适应。α1 负责镇静并会脱敏（先解偶联，随后受体被从突触中移除）；α5 是镇静耐受得以形成的必要条件；而负责抗焦虑的 α2 和 α3 并不适应。因此，那个不再让你困倦的剂量，对记忆和协调能力的损害与第一天完全一样，耐受就是这样悄悄把剂量推高的。",
        "GABA-A 由多種 α 亞型構成，它們以不同的速度適應。α1 負責鎮靜並會脫敏（先解偶聯，隨後受體被從突觸中移除）；α5 是鎮靜耐受得以形成的必要條件；而負責抗焦慮的 α2 和 α3 並不適應。因此，那個不再讓你睏倦的劑量，對記憶和協調能力的損害與第一天完全一樣，耐受就是這樣悄悄把劑量推高的。",
    ),
    "Why these effects differ": ("这些效应为何不同", "這些效應為何不同"),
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
    'Define a unit like "1 capsule = 30 mg" and it appears in the dose picker for that substance. Log half a capsule, get 15 mg.': (
        "定义一个单位，例如“1 胶囊 = 30 mg”，它就会出现在该物质的剂量选择器中。记录半个胶囊，即得 15 mg。",
        "定義一個單位，例如「1 膠囊 = 30 mg」，它就會出現在該物質的劑量選擇器中。記錄半個膠囊，即得 15 mg。",
    ),
    # ---- Approximate dose flag ----
    "Approximate amount": ("近似用量", "近似用量"),
    "Unknown amount": ("用量未知", "用量未知"),
    "unknown amount": ("用量未知", "用量未知"),
    "Logs the dose with no number; it stays out of curves, totals, and tolerance.": (
        "不记录数值；这条记录不会计入曲线、总量和耐受性。",
        "不記錄數值；這筆記錄不會計入曲線、總量和耐受性。",
    ),
    "Logged with no number, so it stays out of curves, totals, and tolerance.": (
        "已记录，但未填数值，因此不计入曲线、总量和耐受性。",
        "已記錄，但未填數值，因此不計入曲線、總量和耐受性。",
    ),
    "Can't tell if this separator marks decimals or thousands. Please retype the amount.": (
        "无法判断这个分隔符表示小数还是千位。请重新输入数量。",
        "無法判斷這個分隔符號表示小數還是千位。請重新輸入數量。",
    ),
    "Shows the dose with a ~; the estimate still drives the curves.": (
        "剂量会显示为 ~；这个估计值仍会用于绘制曲线。",
        "劑量會顯示為 ~；這個估計值仍會用於繪製曲線。",
    ),
    "approximately %@ %@": ("大约 %@ %@", "大約 %@ %@"),
    # The ± on an estimated amount: the field's label, then VoiceOver's reading
    # of a dose ("10 mg, give or take 1") and of the quick-log pill.
    "Might be off by": ("误差范围", "誤差範圍"),
    "%@ %@, give or take %@": ("%@ %@，误差 %@", "%@ %@，誤差 %@"),
    "give or take %@ %@": ("误差 %@ %@", "誤差 %@ %@"),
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
    "nothing comparable to rank it against": ("没有可比对象供排序", "沒有可比對象供排序"),
    "perception": ("感知", "感知"),
    "body": ("身体", "身體"),
    "balanced": ("均衡", "均衡"),
    "%@ to %@ balance": ("%1$@ 与 %2$@ 的平衡", "%1$@ 與 %2$@ 的平衡"),
    "%@ vs %@": ("%1$@ 对 %2$@", "%1$@ 對 %2$@"),
    "%@ at %@": ("%1$@ 于 %2$@", "%1$@ 於 %2$@"),
    "Transporter potency share": ("转运体效价占比", "轉運體效價占比"),
    # ---- Insights › Usage, the analytical sections ----
    "This period": ("本期", "本期"),
    "1Y": ("1年", "1年"),
    "Activity heatmap": ("活动热力图", "活動熱力圖"),
    "Day of week": ("星期分布", "星期分佈"),
    "Hour of day": ("时段分布", "時段分佈"),
    "Hour": ("小时", "小時"),
    "Bucket": ("区间", "區間"),
    "Selected": ("已选中", "已選取"),
    "Trend": ("趋势", "趨勢"),
    "Per week": ("每周", "每週"),
    "%@/wk": ("%@/周", "%@/週"),
    "Dose levels": ("剂量档位", "劑量檔位"),
    "Dose levels over time": ("剂量档位随时间变化", "劑量檔位隨時間變化"),
    "Substance trends": ("物质趋势", "物質趨勢"),
    "Regularity": ("规律性", "規律性"),
    "Used together": ("同时使用", "同時使用"),
    "Very regular": ("非常规律", "非常規律"),
    "Somewhat regular": ("较为规律", "較為規律"),
    "Irregular": ("不规律", "不規律"),
    "Sporadic": ("零星", "零星"),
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
    "Common-dose units by weekday, most on %@": (
        "按星期统计的中等剂量单位，%@ 最多",
        "按星期統計的中等劑量單位，%@ 最多",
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
    "at common or above": (
        "达到中等或以上",
        "達到中等或以上",
    ),
    "at common or above · %lld heavy": (
        "达到中等或以上 · %lld 次大剂量",
        "達到中等或以上 · %lld 次大劑量",
    ),
    "No dose ladders matched": ("没有匹配的剂量阶梯", "沒有匹配的劑量階梯"),
    "No dose levels resolved": ("未能解析出剂量档位", "未能解析出劑量檔位"),
    "No entries in the previous period": ("上一期没有条目", "上一期沒有條目"),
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
    "↑ %lld%% vs previous %@": ("↑ %1$lld%% 相比上一个%2$@", "↑ %1$lld%% 相比上一個%2$@"),
    "↓ %lld%% vs previous %@": ("↓ %1$lld%% 相比上一个%2$@", "↓ %1$lld%% 相比上一個%2$@"),
    "%@ entries across seven equal slices of the period.": (
        "按本期七等分统计的 %@ 条条目。",
        "按本期七等分統計的 %@ 筆條目。",
    ),
    "%@ entries per day": ("每日 %@ 条记录", "每日 %@ 筆記錄"),
    "%@ entries per day, most active on %@": (
        "每日 %1$@ 条条目，%2$@最活跃",
        "每日 %1$@ 筆條目，%2$@最活躍",
    ),
    "%lld entries": ("%lld 条记录", "%lld 筆記錄"),
    "%lld distinct substances": ("%lld 种不同物质", "%lld 種不同物質"),
    "%lld distinct substances, %lld new this period": (
        "%1$lld 种不同物质，本期新增 %2$lld 种",
        "%1$lld 種不同物質，本期新增 %2$lld 種",
    ),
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
    "%lld entries, busiest on %@ with %lld": (
        "%1$lld 条条目，%2$@最多，共 %3$lld 条",
        "%1$lld 筆條目，%2$@最多，共 %3$lld 筆",
    ),
    "%lld entries, busiest on %@, %@ on average": (
        "%1$lld 条条目，%2$@最多，平均 %3$@ 条",
        "%1$lld 筆條目，%2$@最多，平均 %3$@ 筆",
    ),
    "%lld entries: %@": ("%1$lld 条记录：%2$@", "%1$lld 筆記錄：%2$@"),
    "%lld percent of %lld placed doses were common or above, %lld heavy": (
        "在 %2$lld 次可定位的剂量中，百分之 %1$lld 达到中等或以上，其中 %3$lld 次为大剂量",
        "在 %2$lld 次可定位的劑量中，百分之 %1$lld 達到中等或以上，其中 %3$lld 次為大劑量",
    ),
    "No entries could be placed on a dose ladder": (
        "没有条目能对应到剂量阶梯",
        "沒有條目能對應到劑量階梯",
    ),
    "%lld days together, %lld percent of the days either was logged": (
        "共同出现 %1$lld 天，占任一方被记录天数的百分之 %2$lld",
        "共同出現 %1$lld 天，佔任一方被記錄天數的百分之 %2$lld",
    ),
    "%@, about every %@ days across %lld entries": (
        "%1$@，%3$lld 条条目中大约每 %2$@ 天一次",
        "%1$@，%3$lld 筆條目中大約每 %2$@ 天一次",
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
    "Kicks in ~%@ · easing off ~%@": (
        "约 %1$@ 起效 · 约 %2$@ 开始消退",
        "約 %1$@ 起效 · 約 %2$@ 開始消退",
    ),
    "Clear for sleep ~%@, after most bedtimes.": (
        "约 %@ 后才不再影响入睡，晚于多数人的就寝时间。",
        "約 %@ 後才不再影響入睡，晚於多數人的就寢時間。",
    ),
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
    "Each row lists what that source supplied here. Links open the source's own page. Always verify against the original.": (
        "每一行列出该来源在此提供的内容。链接会打开来源自身的页面。请始终对照原始资料核实。",
        "每一行列出該來源在此提供的內容。連結會開啟來源自身的頁面。請始終對照原始資料核實。",
    ),
    # Substance detail: the dose/effects split, the dose-source comparison
    # sheet, the folded Prescribing card, and the Log button under the dose card.
    "Fewer": ("收起", "收起"),
    "Dose sources": ("剂量来源", "劑量來源"),
    "In use": ("使用中", "使用中"),
    "About metabolites": ("关于代谢物", "關於代謝物"),
    "Compare all %lld sources": ("对比全部 %lld 个来源", "對比全部 %lld 個來源"),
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
    "+ %lld chemical names": ("+ %lld 个化学名称", "+ %lld 個化學名稱"),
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
    "Acts on": ("作用靶点", "作用標靶"),
    "reuptake": ("再摄取", "再攝取"),
    "via %@": ("经 %@", "經 %@"),
    "Opens %@": ("打开 %@", "開啟 %@"),
    # Inventory manager: collapsible class sections + class arrangement.
    "Arrange Classes": ("排列类别", "排列類別"),
    "Arrange Classes…": ("排列类别…", "排列類別…"),
    "Collapse All": ("全部收起", "全部收合"),
    "Expand All": ("全部展开", "全部展開"),
    "Double tap to collapse": ("轻点两下以折叠", "點兩下以折疊"),
    "Double tap to expand": ("轻点两下以展开", "點兩下以展開"),
    "Drag to set the order class sections appear in. Reset to let the current sort decide.": (
        "拖动以设置类别分区的显示顺序。重置后将由当前排序方式决定。",
        "拖動以設定類別分區的顯示順序。重置後將由目前排序方式決定。",
    ),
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
    "When several sources report the same fact, such as a dose or a duration, Piru shows the one nearest the top. Drag to set which you trust most.": (
        "当多个来源报告同一事实（如剂量、时长）时，Piru 会显示最靠上的那个。拖动以设置你最信任的来源。",
        "當多個來源報告同一事實（如劑量、時長）時，Piru 會顯示最靠上的那個。拖動以設定你最信任的來源。",
    ),
    "%@, priority %lld": (
        "%1$@，优先级 %2$lld",
        "%1$@，優先順序 %2$lld",
    ),
    # Source-attribution explainer + priority surfacing.
    "Shown from": ("显示来源", "顯示來源"),
    "Why this source": ("为何选此来源", "為何選此來源"),
    "Shown": ("采用", "採用"),
    "Also has this": ("也有此项", "也有此項"),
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
    "Silences everything without losing your choices below.": (
        "静音全部通知，但保留你在下方的选择。",
        "靜音全部通知，但保留你在下方的選擇。",
    ),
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
    "Re-ask %lld": ("第 %lld 次再问", "第 %lld 次再問"),
    "Add Re-ask": (
        "添加再次提醒",
        "新增再次提醒",
    ),
    "Remove Last": ("移除最后一个", "移除最後一個"),
    "5 min": ("5 分钟", "5 分鐘"),
    "10 min": ("10 分钟", "10 分鐘"),
    "15 min": ("15 分钟", "15 分鐘"),
    "20 min": ("20 分钟", "20 分鐘"),
    "30 min": ("30 分钟", "30 分鐘"),
    "45 min": ("45 分钟", "45 分鐘"),
    "60 min": ("60 分钟", "60 分鐘"),
    "Reminders fire at each med's times. Quiet meds share one reminder per time of day. Logging a dose clears its follow-ups.": (
        "提醒按每种药物的设定时间触发。静默用药在每个时段共用一条提醒。记录剂量后后续提醒自动取消。",
        "提醒按每種藥物的設定時間觸發。靜默用藥在每個時段共用一則提醒。記錄劑量後後續提醒自動取消。",
    ),
    "Timed from the typical onset and duration of each dose you log, for its substance and route. These are estimates from published data. Piru doesn't sense anything.": (
        "按你记录的每一剂所属物质和给药途径，根据典型的起效时间和持续时间计时。这些是基于已发表数据的估算。Piru 并不检测你身上的任何东西。",
        "按你記錄的每一劑所屬物質和給藥途徑，根據典型的起效時間和持續時間計時。這些是基於已發表資料的估算。Piru 並不偵測你身上的任何東西。",
    ),
    "Totals include scheduled meds, as-needed doses, and everything else.": (
        "总量包括定时用药、按需用药及其他所有剂量。",
        "總量包括定時用藥、按需用藥及其他所有劑量。",
    ),
    "If a dose isn't logged, ask again after these intervals. Applies to every med. A med can override or opt out in its own settings.": (
        "如果一剂还未记录，就按这些间隔再次提醒。适用于所有用药。每种用药都可以在自己的设置中更改或关闭。",
        "如果一劑還未記錄，就按這些間隔再次提醒。適用於所有用藥。每種用藥都可以在自己的設定中更改或關閉。",
    ),
    "Notifications Enabled": ("通知已开启", "通知已開啟"),
    "Notifications Are Off": ("通知已关闭", "通知已關閉"),
    "Allow Notifications": ("允许通知", "允許通知"),
    "Asking…": ("正在请求…", "正在請求…"),
    "Checking Permission…": ("正在检查权限…", "正在檢查權限…"),
    "Next: %@": ("下一次：%@", "下一次：%@"),
    "Hydration Reminders": ("补水提醒", "補水提醒"),
    "Sleep Reminders": ("睡眠提醒", "睡眠提醒"),
    "Phase Alerts": ("阶段提醒", "階段提醒"),
    "Cumulative Dose Warnings": ("累积剂量警告", "累積劑量警告"),
    "Low Stock Alerts": ("低库存提醒", "低庫存提醒"),
    "Timing cues at onset, come-up, and peak so you can anchor what you feel to the timeline.": (
        "在起效、上升期和高峰期时给出时间提示，让你把感受对应到时间线上。",
        "在起效、上升期和高峰期時給出時間提示，讓你把感受對應到時間線上。",
    ),
    "A heads-up when something you track runs low or out, before the empty bottle surprises you.": (
        "当你追踪的物品所剩不多或已用完时提前提醒，别等到瓶子空了才发现。",
        "當你追蹤的物品所剩不多或已用完時提前提醒，別等到瓶子空了才發現。",
    ),
    "Notification Settings": ("通知设置", "通知設定"),
    # Notifications: occurrences, next dose, quiet hours, actions, progressive
    # onboarding.
    "Quiet Hours": ("勿扰时段", "勿擾時段"),
    "Start time": ("开始时间", "開始時間"),
    "End time": ("结束时间", "結束時間"),
    "Start": ("开始", "開始"),
    "End": ("结束", "結束"),
    "Skip Today": ("今天跳过", "今天跳過"),
    "Notifications, your pick": ("通知，由你决定", "通知，由你決定"),
    "Choose what Piru may send. Everything stays adjustable in Settings, switch by switch.": (
        "选择 Piru 可以发送的内容。所有开关之后都能在设置中逐一调整。",
        "選擇 Piru 可以傳送的內容。所有開關之後都能在設定中逐一調整。",
    ),
    "Never miss a dose": ("不漏掉任何一剂", "不漏掉任何一劑"),
    "Reminders at each routine's time and, if you want, a gentle re-ask a little later, like snooze.": (
        "在每个日常设定的时间提醒你，如果需要，稍后还会像闹钟稍后提醒一样轻轻再问一次。",
        "在每個日常設定的時間提醒你，如果需要，稍後還會像鬧鐘稍後提醒一樣輕輕再問一次。",
    ),
    "During a session": (
        "场次进行中",
        "場次進行中",
    ),
    "Hydration and wind-down nudges, wearing-off alerts, and onset/peak timing cues while something is active.": (
        "在有物质起效期间，提供补水与放松提醒、药效消退警示，以及起效/高峰期时间提示。",
        "在有物質起效期間，提供補水與放鬆提醒、藥效消退警示，以及起效/高峰期時間提示。",
    ),
    "A safety net": ("一道安全网", "一道安全網"),
    "A heads-up if one substance's daily total climbs into a heavy range, or tracked stock runs low.": (
        "当某一物质的当日总量攀升至大剂量范围，或追踪的库存不足时提醒你。",
        "當某一物質的當日總量攀升至大劑量範圍，或追蹤的庫存不足時提醒你。",
    ),
    # Snooze-style routine follow-up reminders.
    "Time Sensitive": ("时效性通知", "時效性通知"),
    "Time Sensitive notifications can break through Focus modes and the notification summary. Turn off any you'd rather have wait.": (
        "时效性通知可以突破专注模式和通知摘要。不希望立即送达的可以在这里关闭。",
        "時效性通知可以突破專注模式和通知摘要。不希望立即送達的可以在這裡關閉。",
    ),
    "Ask Again": ("再次提醒", "再次提醒"),
    "Calibrated": ("已校准", "已校準"),
    "%lld min later": ("%lld 分钟后", "%lld 分鐘後"),
    "%lld h later": ("%lld 小时后", "%lld 小時後"),
    "Releaser": ("释放剂", "釋放劑"),
    "Reference dose": ("参考剂量", "參考劑量"),
    "Species": ("物种", "物種"),
    "µ-opioid drive": ("µ-阿片受体驱动", "µ-鴉片受體驅動"),
    "GABA-A drive": ("GABA-A 驱动", "GABA-A 驅動"),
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
    "Synced from Apple Health. Check the number looks right.": (
        "已从“健康”同步。请确认数值无误。",
        "已從「健康」同步。請確認數值無誤。",
    ),
    "Sync your journal": (
        "同步你的日记",
        "同步你的日記",
    ),
    "Keep your journal on your other devices, and share it with people you choose. Sync stays off until you turn it on.": (
        "让日记出现在你的其他设备上，并分享给你选择的人。在你开启之前，同步一直保持关闭。",
        "讓日記出現在你的其他裝置上，並分享給你選擇的人。在你開啟之前，同步一直保持關閉。",
    ),
    "Sealed on this device": (
        "在本设备上加密封存",
        "在本裝置上加密封存",
    ),
    "Each change is encrypted here and sealed to your other devices and the people you share with.": (
        "每项更改都在本设备上加密，并封存为只有你的其他设备和你分享的对象才能打开。",
        "每項更改都在本裝置上加密，並封存為只有你的其他裝置和你分享的對象才能打開。",
    ),
    "Deleted once delivered": (
        "送达即删除",
        "送達即刪除",
    ),
    "Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.": (
        "Piru 的中继服务器只负责转发封存的更改，每项更改送达后即删除，因此 Piru 和任何中间方都无法读取或修改它们。",
        "Piru 的中繼伺服器只負責轉送封存的更改，每項更改送達後即刪除，因此 Piru 和任何中間方都無法讀取或修改它們。",
    ),
    "You choose who": (
        "由你决定分享给谁",
        "由你決定分享給誰",
    ),
    "Your other devices join once sync is on there too. A person sees your journal only after you share it with them.": (
        "你的其他设备在也开启同步后加入。只有在你分享给某人之后，对方才能看到你的日记。",
        "你的其他裝置在也開啟同步後加入。只有在你分享給某人之後，對方才能看到你的日記。",
    ),
    "Turn On Sync": (
        "开启同步",
        "開啟同步",
    ),
    "Sync": (
        "同步",
        "同步",
    ),
    "Each change is signed with Ed25519 and encrypted with its own ChaCha20-Poly1305 key, which is sealed to every receiving device with HPKE (X25519). A device's keys never leave it.": (
        "每项更改都用 Ed25519 签名，并用它自己的 ChaCha20-Poly1305 密钥加密；该密钥用 HPKE（X25519）为每台接收设备封存。设备的密钥从不离开该设备。",
        "每項更改都用 Ed25519 簽署，並用它自己的 ChaCha20-Poly1305 金鑰加密；該金鑰用 HPKE（X25519）為每台接收裝置封存。裝置的金鑰從不離開該裝置。",
    ),
    "Couldn't read a weight from Health. Set it above instead.": (
        "无法从“健康”读取体重，请在上方手动设置。",
        "無法從「健康」讀取體重，請在上方手動設定。",
    ),
    "Connecting…": ("连接中…", "連線中…"),
    "Alcohol": ("酒精", "酒精"),
    "A couple of drinks, with the heart rate a watch recorded alongside.": (
        "两杯酒，以及手表同时记录的心率。",
        "兩杯酒，以及手錶同時記錄的心率。",
    ),
    "Example chart: an alcohol effect curve with heart rate rising and falling alongside it.": (
        "示例图表：酒精效应曲线，心率随之起伏。",
        "範例圖表：酒精效應曲線，心率隨之起伏。",
    ),
    # Apple Health settings and the session vitals discovery banner.
    "Dismiss": ("关闭", "關閉"),
    "See your heart rate here": ("在这里查看你的心率", "在這裡查看你的心率"),
    "Turn On Apple Health": ("开启“健康”", "開啟「健康」"),
    # Apple Health settings: weight footnotes by source.
    "Use the average (%@)": ("使用平均值（%@）", "使用平均值（%@）"),
    "Show heart data on sessions": (
        "在场次中显示心脏数据",
        "在場次中顯示心臟資料",
    ),
    "Heart data": (
        "心脏数据",
        "心臟資料",
    ),
    "On": ("开", "開"),
    "Off": ("关", "關"),
    "avg %lld · peak %lld bpm": ("平均 %lld · 峰值 %lld bpm", "平均 %lld · 峰值 %lld bpm"),
    "%lld bpm": ("%lld bpm", "%lld bpm"),
    "Elevated vs your resting %lld bpm": ("高于静息心率 %lld bpm", "高於靜息心率 %lld bpm"),
    "Includes %lld min of workout, which the dose rows leave out": (
        "其中含 %lld 分钟锻炼，单次用药行已排除",
        "其中含 %lld 分鐘運動，單次用藥列已排除",
    ),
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
    "Share Current State": ("分享当前状态", "分享目前狀態"),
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
    "PK columns": (
        "药代动力学列",
        "藥物動力學欄",
    ),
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
    "%lld in the last 14 days": ("过去 14 天共 %lld 次", "過去 14 天共 %lld 次"),
    "%@ this month": ("本月 %@", "本月 %@"),
    "This month's adherence calendar": ("本月依从性日历", "本月依從性日曆"),
    "Morphine": ("吗啡", "嗎啡"),
    "Codeine": ("可待因", "可待因"),
    "Tramadol": ("曲马多", "曲馬多"),
    "Tapentadol": ("他喷他多", "他噴他多"),
    "Methadone": ("美沙酮", "美沙酮"),
    "Buprenorphine": ("丁丙诺啡", "丁丙諾啡"),
    "Don't use alone and don't mix with other downers. An overdose is a sudden blackout with no warning. You can't naloxone yourself, so someone with you needs it and should call emergency services.": (
        "不要独自使用，也不要与其他抑制剂混用。过量会毫无预兆地突然失去意识。你无法给自己使用纳洛酮，因此身边的人需要备有纳洛酮，并应拨打急救电话。",
        "不要獨自使用，也不要與其他抑制劑混用。過量會毫無預兆地突然失去意識。你無法給自己使用納洛酮，因此身邊的人需要備有納洛酮，並應撥打急救電話。",
    ),
    "%lld%% tolerance": ("耐受 %lld%%", "耐受 %lld%%"),
    "Education": ("学习", "學習"),
    "How dosing, tolerance, and recovery work": (
        "了解给药、耐受与恢复的原理",
        "了解給藥、耐受與恢復的原理",
    ),
    "Expand": ("展开", "展開"),
    "%@ + %@": ("%@ + %@", "%@ + %@"),
    "Pharma Table": ("药理表格", "藥理表格"),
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
    # Tolerance: stimulant CV two-mechanism copy (§6) and the Insights card (§7).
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
    "· %@ std drinks": ("· %@ 标准杯", "· %@ 標準杯"),
    "Drink: %@": ("饮品：%@", "飲品：%@"),
    "Log %@, %@": ("记录 %@，%@", "記錄 %@，%@"),
    # Tolerance tool toolbar: Mail-style options menu and per-substance mode.
    # "By mechanism" is in the tolerance-explainer block below.
    "By substance": ("按物质", "按物質"),
    "Display options": ("显示选项", "顯示選項"),
    "Log a few doses and each substance's tolerance shows up here.": (
        "记录几次剂量后，每种物质的耐受性都会显示在这里。",
        "記錄幾次劑量後，每種物質的耐受性都會顯示在這裡。",
    ),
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
    "How much detail?": ("想看多少细节？", "想看多少細節？"),
    "Piru can keep it simple or go deep into the pharmacology. Change this anytime in Settings.": (
        "Piru 可以保持简洁，也可以深入药理。随时可在设置中更改。",
        "Piru 可以保持簡潔，也可以深入藥理。隨時可在設定中更改。",
    ),
    "Turning On…": ("正在开启…", "正在開啟…"),
    "Your data lives here": ("你的数据都在这里", "你的資料都在這裡"),
    "Not Now": ("暂不", "暫不"),
    "You're all set": ("一切就绪", "一切就緒"),
    "Live Activity, when you want it": ("需要时，随手开启实时活动", "需要時，隨手開啟即時動態"),
    "Start one from any active session to watch it on your Lock Screen.": (
        "从任何进行中的场次开启，即可在锁定屏幕上查看。",
        "從任何進行中的場次開啟，即可在鎖定畫面上查看。",
    ),
    "Track your stock": ("追踪你的库存", "追蹤你的庫存"),
    "Keep tabs on what you have on hand and get a heads-up when it runs low.": (
        "随时掌握你的现有量，库存不足时提醒你。",
        "隨時掌握你的現有量，庫存不足時提醒你。",
    ),
    "Back up anytime": ("随时备份", "隨時備份"),
    "Start Using Piru": ("开始使用 Piru", "開始使用 Piru"),
    "Log it in seconds": ("几秒即可记录", "幾秒即可記錄"),
    "1,500+ substances": ("1,500+ 种物质", "1,500+ 種物質"),
    "Browse by family: dosing, duration, effects, and interactions, sourced and cited.": (
        "按类别浏览：剂量、持续时间、效果与相互作用，皆有来源和引用。",
        "按類別瀏覽：劑量、持續時間、效果與相互作用，皆有來源與引用。",
    ),
    "See your patterns": ("看清你的规律", "看清你的規律"),
    "Morning": ("上午", "上午"),
    "Afternoon": ("下午", "下午"),
    "Evening": ("晚上", "晚上"),
    "Night": ("夜间", "夜間"),
    "Half-Life": ("半衰期", "半衰期"),
    "Your body weight": ("你的体重", "你的體重"),
    "Continue": ("继续", "繼續"),
    "Bring your history": ("带上你的历史记录", "帶上你的歷史記錄"),
    "Import complete. Your data is ready.": (
        "导入完成，你的数据已就绪。",
        "匯入完成，你的資料已就緒。",
    ),
    "Piru backup": ("Piru 备份", "Piru 備份"),
    "Restore a full journal you exported from Piru.": (
        "恢复你从 Piru 导出的完整日记。",
        "還原你從 Piru 匯出的完整日記。",
    ),
    "PsyLog format": ("PsyLog 格式", "PsyLog 格式"),
    "Import from PsyLog or any app that shares its format, both old and new versions.": (
        "从 PsyLog 或任何使用该格式的应用导入，新旧版本均支持。",
        "從 PsyLog 或任何使用該格式的應用程式匯入，新舊版本皆支援。",
    ),
    "Start Fresh": ("从头开始", "從頭開始"),
    "Tap here any time to record what you've taken. It only takes a few seconds.": (
        "随时点这里记录你所摄入的。只需几秒钟。",
        "隨時點這裡記錄你所攝入的。只需幾秒鐘。",
    ),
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
    "Marks the amount after this as a full supply, so the bar can show how full you are. Leave off if this isn't a full restock.": (
        "将此操作后的数量标记为满量，进度条便能显示你的充足程度。如果这不是一次补满，请关闭。",
        "將此操作後的數量標記為滿量，進度條便能顯示你的充足程度。如果這不是一次補滿，請關閉。",
    ),
    "Custom substance. Its doses count by exact name match.": (
        "自定义物质。其剂量按名称精确匹配计入。",
        "自訂物質。其劑量按名稱精確匹配計入。",
    ),
    "Stock of": ("库存类型", "庫存類型"),
    "Doses of the chosen form come off this item. An item set to Any takes the rest.": (
        "所选形式的剂量从此项目中扣除。设为“任意”的项目承担其余剂量。",
        "所選形式的劑量從此項目中扣除。設為「任意」的項目承擔其餘劑量。",
    ),
    "Restock": ("补充", "補充"),
    "Track": ("追踪", "追蹤"),
    "Not tracked": ("未追踪", "未追蹤"),
    "On hand": ("现有量", "現有量"),
    "Baseline (100%)": (
        "基准量（100%）",
        "基準量（100%）",
    ),
    "Single dose": ("单次剂量", "單次劑量"),
    "Warn when below": ("低于此值时提醒", "低於此值時提醒"),
    "The exact amount you have now. Changing it is logged as a correction.": (
        "你当前的确切数量。修改后会记录为一次校正。",
        "你目前的確切數量。修改後會記錄為一次校正。",
    ),
    "The amount that counts as a full supply for the bar. Set to 0 to hide the bar.": (
        "作为进度条满量基准的数量。设为 0 可隐藏进度条。",
        "作為進度條滿量基準的數量。設為 0 可隱藏進度條。",
    ),
    "Used to show how many doses you have left. Set to 0 to disable.": (
        "用于显示你还剩多少次剂量。设为 0 可停用。",
        "用於顯示你還剩多少次劑量。設為 0 可停用。",
    ),
    "Your remaining amount stands out once it drops below this. Set to 0 to disable.": (
        "当剩余量低于此值时会突出显示。设为 0 可停用。",
        "當剩餘量低於此值時會突出顯示。設為 0 可停用。",
    ),
    "History": ("历史记录", "歷史記錄"),
    "Initial": ("初始量", "初始量"),
    "Adjustment": ("校正", "校正"),
    "Out": ("用尽", "用盡"),
    "Out of stock": ("库存用尽", "庫存用盡"),
    "Run-out estimate": ("用尽预估", "用盡預估"),
    "Estimated from your average daily use over the last 7 days. Shown only when you've dosed on most days, so a one-off doesn't skew it.": (
        "根据你过去 7 天的日均用量估算。仅在大多数日子都用药时显示，以免偶尔一次造成偏差。",
        "根據你過去 7 天的日均用量估算。僅在大多數日子都用藥時顯示，以免偶爾一次造成偏差。",
    ),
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
    "Piru and PsychonautWiki files are plain JSON. Imports add to your journal (duplicates skipped). Encrypted restores can merge or replace. Inventory is included in Piru and encrypted backups, but not PsychonautWiki files.": (
        "Piru 和 PsychonautWiki 文件是纯 JSON。导入会添加到你的日记（重复项跳过）。加密备份可合并或替换。库存包含在 Piru 和加密备份中，但不含 PsychonautWiki 文件。",
        "Piru 和 PsychonautWiki 檔案是純 JSON。匯入會新增到你的日記（重複項略過）。加密備份可合併或取代。庫存包含在 Piru 和加密備份中，但不含 PsychonautWiki 檔案。",
    ),
    # Pharmacology card: the nav-bar detail-level (tier) switcher and merged card.
    "Detail level": ("详细程度", "詳細程度"),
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
    "Measures the dose needed to actually switch the target on or block it, rather than just stick to it. These run about 10× higher than binding, so the dots use a matching scale (under 1 µM strong, over 10 µM weak).": (
        "衡量真正激活或阻断靶点（而非仅仅附着其上）所需的剂量。其数值通常比结合亲和力高约 10 倍，因此圆点采用相应的刻度（低于 1 µM 为强，高于 10 µM 为弱）。",
        "衡量真正活化或阻斷靶點（而非僅僅附著其上）所需的劑量。其數值通常比結合親和力高約 10 倍，因此圓點採用相應的刻度（低於 1 µM 為強，高於 10 µM 為弱）。",
    ),
    # Metabolic-modulation headlines (no substrate or period: the reader is on the
    # substance's own card) and the per-card help-sheet "about" text.
    "Repeated doses build up faster than the dose suggests": (
        "反复用药会比单次剂量所暗示的更快蓄积",
        "反覆用藥會比單次劑量所暗示的更快蓄積",
    ),
    "%@ may raise levels": ("%@ 可能升高其血药浓度", "%@ 可能升高其血中濃度"),
    "%@ may lower levels": ("%@ 可能降低其血药浓度", "%@ 可能降低其血中濃度"),
    "How the drug acts in the body: which receptors and transporters it targets, and what it does at each (switches them on, blocks them, and so on). The dots show how strongly it acts at each target.": (
        "药物在体内如何起作用：它作用于哪些受体和转运体，以及在每个靶点上做什么（激活、阻断等）。圆点表示它在各靶点上的作用强度。",
        "藥物在體內如何起作用：它作用於哪些受體和轉運體，以及在每個靶點上做什麼（活化、阻斷等）。圓點表示它在各靶點上的作用強度。",
    ),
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
    "How long after taking it the level in your blood is highest, roughly when effects peak.": (
        "用药后多久血液中的浓度达到最高，大致也是效果最强的时刻。",
        "用藥後多久血液中的濃度達到最高，大致也是效果最強的時刻。",
    ),
    "The time for your body to clear half of what's left. It takes about five half-lives to clear almost all of it.": (
        "身体清除掉其中一半所需的时间。大约经过五个半衰期才能几乎完全清除。",
        "身體清除掉其中一半所需的時間。大約經過五個半衰期才能幾乎完全清除。",
    ),
    "The share that rides along stuck to blood proteins. Only the unbound rest is free to act.": (
        "附着在血浆蛋白上随之运行的比例。只有未结合的那部分才能发挥作用。",
        "附著在血漿蛋白上隨之運行的比例。只有未結合的那部分才能發揮作用。",
    ),
    "How widely the drug spreads from blood into the rest of the body. A bigger number means it soaks into tissues rather than staying in the blood.": (
        "药物从血液扩散到全身其他部位的广泛程度。数值越大，表示它越多渗入组织而非停留在血液中。",
        "藥物從血液擴散到全身其他部位的廣泛程度。數值越大，表示它越多滲入組織而非停留在血液中。",
    ),
    "How fast your body removes the drug, mostly via the liver and kidneys.": (
        "身体清除药物的速度，主要通过肝脏和肾脏。",
        "身體清除藥物的速度，主要透過肝臟和腎臟。",
    ),
    "The highest concentration reached in the blood after a dose.": (
        "一次用药后血液中达到的最高浓度。",
        "一次用藥後血液中達到的最高濃度。",
    ),
    "A quick read of how potent the drug is at that target: three dots is strong, one is weak. The same scale is used on the Mechanism card.": (
        "快速判断药物对该靶点的作用强度：三个点表示强，一个点表示弱。与“作用机制”卡片使用同一标准。",
        "快速判斷藥物對該靶點的作用強度：三個點表示強，一個點表示弱。與「作用機制」卡片使用同一標準。",
    ),
    "The concentration unit these values use. Lower numbers always mean the drug works at smaller amounts.": (
        "这些数值所用的浓度单位。数字越小，表示药物在更低的量下就能起作用。",
        "這些數值所用的濃度單位。數字越小，表示藥物在更低的量下就能起作用。",
    ),
    "Many values come from animal or lab-dish studies. The source tag says which; human data is the most reliable.": (
        "许多数值来自动物或体外（培养皿）实验。来源标签会标明属于哪一种；人体数据最为可靠。",
        "許多數值來自動物或體外（培養皿）實驗。來源標籤會標明屬於哪一種；人體資料最為可靠。",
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
    "Often mis-sold as MDMA / “molly,” but it is pharmacologically a reuptake blocker: longer, more stimulant and anxiogenic, and more dangerous on an empathogen-style redose.": (
        "常被冒充为 MDMA／“molly”出售，但其药理上是再摄取抑制剂：作用更持久、更偏兴奋和致焦虑，按共情剂的方式补服时更危险。",
        "常被冒充為 MDMA／「molly」出售，但其藥理上是再攝取抑制劑：作用更持久、更偏興奮和致焦慮，按共情劑的方式補服時更危險。",
    ),
    # ProvenanceBadge — method labels + accessibility
    "Human": ("人体", "人體"),
    "Rat": ("大鼠", "大鼠"),
    "Mouse": ("小鼠", "小鼠"),
    "Animal": ("动物", "動物"),
    "In-vitro": ("体外", "體外"),
    "Aggregated": ("综合来源", "綜合來源"),
    "Curated": ("人工整理", "人工整理"),
    "human assay": (
        "人源测定",
        "人源測定",
    ),
    "rat assay": ("大鼠实验", "大鼠實驗"),
    "mouse assay": ("小鼠实验", "小鼠實驗"),
    "animal assay": ("动物实验", "動物實驗"),
    "in-vitro assay": (
        "体外测定",
        "體外測定",
    ),
    "aggregator source": ("综合来源", "綜合來源"),
    "curated entry": ("人工整理条目", "人工整理條目"),
    "Evidence source: %@, %@": (
        "证据来源：%@，%@",
        "證據來源：%@，%@",
    ),
    # ContraceptionCautionBanner
    "May reduce hormonal birth-control efficacy": (
        "可能降低激素类避孕药的效果",
        "可能降低激素類避孕藥的效果",
    ),
    "Induces %@, which clears the hormones in the combined pill, patch, ring, implant and hormonal IUD and lowers their levels. Anyone relying on hormonal contraception should consider a backup method. Often noted on the label, but easy to miss.": (
        "可诱导 %@，加速复方口服避孕药、避孕贴剂、阴道避孕环、皮下埋植剂及含激素宫内节育器中激素的代谢，从而降低其血药浓度。依赖激素类避孕的人群应考虑采用备用避孕措施。说明书中通常有提示，但容易被忽略。",
        "可誘導 %@，加速複方口服避孕藥、避孕貼劑、陰道避孕環、皮下埋植劑及含激素宮內節育器中激素的代謝，從而降低其血藥濃度。依賴激素類避孕的人群應考慮採用備用避孕措施。說明書中通常有提示，但容易被忽略。",
    ),
    # MetabolicModulation catalog — modafinil / armodafinil as CYP3A4 inducers
    "Modafinil": ("莫达非尼", "莫達非尼"),
    "Armodafinil": ("阿莫达非尼", "阿莫達非尼"),
    # CeilingEffectToolView — gabapentinoid comparison card + readouts
    "Same class, opposite behavior": ("同类药物，行为相反", "同類藥物，行為相反"),
    "Bioavailability versus dose: gabapentin falls as the dose rises, pregabalin stays flat.": (
        "生物利用度随剂量的变化：加巴喷丁随剂量升高而下降，普瑞巴林保持平稳。",
        "生體可用率隨劑量的變化：加巴噴丁隨劑量升高而下降，普瑞巴林保持平穩。",
    ),
    "Saturable absorption: exposure climbs slower than dose": (
        "可饱和吸收：暴露量的上升慢于剂量",
        "可飽和吸收：暴露量的上升慢於劑量",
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
    "Predicted": (
        "预测",
        "預測",
    ),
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
    "Based on first-pass metabolism of oral THC · educational. Onset and duration vary with dose, product, and tolerance.": (
        "基于口服 THC 的首过代谢 · 仅供教育参考。起效与持续时间因剂量、产品和耐受性而异。",
        "基於口服 THC 的首過代謝 · 僅供教育參考。起效與持續時間因劑量、產品和耐受性而異。",
    ),
    "Based on your self-reported alcohol flush · educational.": (
        "依据你自报的喝酒脸红 · 仅供参考。",
        "依據你自報的喝酒臉紅 · 僅供參考。",
    ),
    "Don't try to 'figure it all out' right now. Integration takes days.": (
        "现在不要试图“想通一切”。整合需要数天。",
        "現在不要試圖「想通一切」。整合需要數天。",
    ),
    "Doses are milligrams of THC. Flower needed ≈ desired THC ÷ the strain's %THC (e.g. 3 mg ÷ 18% ≈ 0.02 g). Smoking loses 50–80% to combustion, so real flower amounts run higher.": (
        "剂量是 THC 的毫克数。所需花量 ≈ 目标 THC ÷ 品系的 THC 含量百分比（例如 3 mg ÷ 18% ≈ 0.02 g）。吸食会因燃烧损失 50–80%，因此实际所需花量更高。",
        "劑量是 THC 的毫克數。所需花量 ≈ 目標 THC ÷ 品系的 THC 含量百分比（例如 3 mg ÷ 18% ≈ 0.02 g）。吸食會因燃燒損失 50–80%，因此實際所需花量更高。",
    ),
    "Estimates from primary literature.": (
        "数据为原始文献中的估计值。",
        "資料為原始文獻中的估計值。",
    ),
    "Kick-in and wear-off come from this med's own duration data, the same model the timeline draws. An estimate.": (
        "起效与消退时间来自这款药物自身的持续时间数据，与时间线所用的模型相同。这是估算。",
        "起效與消退時間來自這款藥物自身的持續時間資料，與時間線所用的模型相同。這是估算。",
    ),
    "Runs down with use and returns over weeks. MDMA-type use is slower because it dents serotonin supply as well as the receptors.": (
        "用着用着会减弱，要好几周才回得来。MDMA 这类更慢，因为它除了受体，还会消耗血清素的储备。",
        "用著用著會減弱，要好幾週才回得來。MDMA 這類更慢，因為它除了受體，還會消耗血清素的儲備。",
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
    "Real but bounded": ("确有影响但有限", "確有影響但有限"),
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
    "The rest of the family": ("同类其他药物", "同類其他藥物"),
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
    "Which class this belongs in is argued over; the label is the conventional one.": (
        "它该归到哪一类是有争议的；这个标签是约定俗成的说法。",
        "它該歸到哪一類是有爭議的；這個標籤是約定俗成的說法。",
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
    "Blocks the noradrenaline transporter and leaves the other two. In the prefrontal cortex that same transporter is what clears dopamine, so the effect there is not as purely noradrenergic as the name reads.": (
        "只阻断去甲肾上腺素转运体，另外两种不动。在前额叶皮层，清除多巴胺的正是同一个转运体，所以那里的作用并不像名字读起来那样纯粹是去甲肾上腺素性的。",
        "只阻斷正腎上腺素轉運體，另外兩種不動。在前額葉皮質，清除多巴胺的正是同一個轉運體，所以那裡的作用並不像名字讀起來那樣純粹是正腎上腺素性的。",
    ),
    "Blocks noradrenaline and dopamine reuptake and leaves serotonin alone, which puts it at the activating end of the family.": (
        "阻断去甲肾上腺素和多巴胺的再摄取，不动血清素，因此处于这一类里偏兴奋的一端。",
        "阻斷正腎上腺素和多巴胺的再攝取，不動血清素，因此處於這一類裡偏興奮的一端。",
    ),
    "Blocks serotonin reuptake and acts on several serotonin receptors directly, agonist at some and antagonist at others. The receptor work is what separates it from an SSRI, not the transporter block they share.": (
        "既阻断血清素再摄取，又直接作用于多个血清素受体，对一些是激动，对另一些是拮抗。把它和SSRI区分开的是受体上的这部分作用，而不是两者共有的转运体阻断。",
        "既阻斷血清素再攝取，又直接作用於多個血清素受體，對一些是促效，對另一些是拮抗。把它和SSRI區分開的是受體上的這部分作用，而不是兩者共有的轉運體阻斷。",
    ),
    "Blocks serotonin and noradrenaline reuptake like an SNRI, and also histamine, muscarinic and α₁ receptors. That extra binding is the sedation, the dry mouth, and the narrow margin in overdose.": (
        "像SNRI一样阻断血清素和去甲肾上腺素的再摄取，同时还结合组胺、毒蕈碱和α₁受体。多出来的这部分结合，就是镇静、口干，以及过量时安全范围狭窄的来源。",
        "像SNRI一樣阻斷血清素和正腎上腺素的再攝取，同時還結合組織胺、蕈毒鹼和α₁受體。多出來的這部分結合，就是鎮靜、口乾，以及過量時安全範圍狹窄的來源。",
    ),
    "Blocks the enzyme that breaks monoamines down, rather than the transporters that recycle them, so all three rise. The tyramine restriction and the long interaction list both follow from that.": (
        "阻断的是分解单胺的酶，而不是回收它们的转运体，所以三种单胺都会升高。酪胺饮食限制和那一长串相互作用，都由此而来。",
        "阻斷的是分解單胺的酶，而不是回收它們的轉運體，所以三種單胺都會升高。酪胺飲食限制和那一長串交互作用，都由此而來。",
    ),
    "Blocks 5-HT₂A while weakly inhibiting serotonin reuptake. The receptor block dominates at low doses, which is why trazodone reached far more people as a sleep drug than as an antidepressant.": (
        "阻断5-HT₂A，同时弱抑制血清素再摄取。低剂量时受体阻断占主导，这就是曲唑酮作为助眠药的使用者远多于作为抗抑郁药的原因。",
        "阻斷5-HT₂A，同時弱抑制血清素再攝取。低劑量時受體阻斷佔主導，這就是曲唑酮作為助眠藥的使用者遠多於作為抗憂鬱藥的原因。",
    ),
    "Raises noradrenaline and serotonin release by blocking the α₂ autoreceptors that normally brake it, instead of blocking reuptake. The H₁ block alongside it is the sedation and the appetite.": (
        "通过阻断本来起刹车作用的α₂自身受体来提高去甲肾上腺素和血清素的释放，而不是阻断再摄取。与之并行的H₁阻断，就是镇静和食欲的来源。",
        "透過阻斷本來起煞車作用的α₂自身受體來提高正腎上腺素和血清素的釋放，而不是阻斷再攝取。與之並行的H₁阻斷，就是鎮靜和食慾的來源。",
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
    "GABA (benzos / alcohol)": ("GABA（苯二氮䓬／酒精）", "GABA（苯二氮平／酒精）"),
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
    "Your brain adapts to what you keep giving it": (
        "你一直用，大脑就会去适应它",
        "你一直用，大腦就會去適應它",
    ),
    "Use a drug repeatedly and your brain learns to expect it, then pushes back to cancel the effect, so the same dose does less. That push-back is tolerance. Stop, and it relaxes back. It's not the drug “running out”; it's your system re-balancing around it.": (
        "一种药你反复用，大脑就学会了预判它，然后反过来抵消它的作用，所以同样的剂量效果就变小了。这种反向的推力就是耐受。你一停，它又会慢慢松回去。这不是药“用完了”，而是你的身体在围着它重新找平衡。",
        "一種藥你反覆用，大腦就學會了預判它，然後反過來抵消它的作用，所以同樣的劑量效果就變小了。這種反向的推力就是耐受。你一停，它又會慢慢鬆回去。這不是藥「用完了」，而是你的身體在圍著它重新找平衡。",
    ),
    "Why stopping can feel like the opposite": (
        "为什么一停反而像反过来了",
        "為什麼一停反而像反過來了",
    ),
    "When you stop, that push-back is briefly left unopposed, which is why withdrawal or a comedown often feels like the mirror of the drug's effects (a stimulant's flatness, an opioid's aches).": (
        "你一停，这股反向的推力会有一阵子没了对手，所以戒断或者下头往往像药效的镜像（兴奋剂之后的提不起劲、阿片之后的浑身酸痛）。",
        "你一停，這股反向的推力會有一陣子沒了對手，所以戒斷或者下頭往往像藥效的鏡像（興奮劑之後的提不起勁、鴉片之後的渾身痠痛）。",
    ),
    "The idea": ("原理", "原理"),
    "Within a session": (
        "同一场次之内",
        "同一場次之內",
    ),
    "Over days to weeks": ("几天到几周之间", "幾天到幾週之間"),
    "Receptors and enzymes adjust, and your baseline shifts down. This is the tolerance most people mean, and what the bar on each card shows. It returns once you stop, at a pace set by the receptor.": (
        "受体和酶会做出调整，你的基线也往下移。大多数人说的耐受就是这种，每张卡片上那条进度条显示的也是它。停用后基线就会回升，快慢由受体决定。",
        "受體和酶會做出調整，你的基線也往下移。大多數人說的耐受就是這種，每張卡片上那條進度條顯示的也是它。停用後基線就會回升，快慢由受體決定。",
    ),
    "With heavy, prolonged use": ("长期大量使用之后", "長期大量使用之後"),
    "This can entrench a deeper change that takes months to relax. It shows up only well past everyday or therapeutic doses.": (
        "这会留下一种更深的变化，要好几个月才松得下来。它只在远超日常或治疗剂量时才出现。",
        "這會留下一種更深的變化，要好幾個月才鬆得下來。它只在遠超日常或治療劑量時才出現。",
    ),
    "Three timescales": ("三种时间尺度", "三種時間尺度"),
    "Two different drugs that hit the same receptor share tolerance. Recent LSD blunts a mushroom trip because both work at 5-HT2A; one benzodiazepine carries to another; one opioid to the next. That's why tolerance is tracked per receptor here, and why a “new” drug in the same family can still feel weak.": (
        "两种不同的药只要作用在同一个受体上，就会共享耐受。最近用过 LSD 会让蘑菇的体验变弱，因为两者都作用在 5-HT2A 上；一种苯二氮䓬会带到另一种；一种阿片类药物会带到下一种。所以这里的耐受是按受体来算的，也是为什么同一类里一种“新”药用起来还是可能很弱。",
        "兩種不同的藥只要作用在同一個受體上，就會共享耐受。最近用過 LSD 會讓蘑菇的體驗變弱，因為兩者都作用在 5-HT2A 上；一種苯二氮平會帶到另一種；一種鴉片類藥物會帶到下一種。所以這裡的耐受是按受體來算的，也是為什麼同一類裡一種「新」藥用起來還是可能很弱。",
    ),
    "Your body learns when to brace": ("你的身体会学着做好准备", "你的身體會學著做好準備"),
    "When a drug is taken repeatedly in the same place, with the same ritual, the body learns to pre-compensate. It starts pushing back before the dose even arrives. That conditioned response is a real part of tolerance: you feel less, partly because your system saw the cues and braced for it.": (
        "在同一个地方、按同一套习惯反复用药，身体会学着提前代偿。还没等剂量生效就开始做出反向调整。这种条件反应确实是耐受的一部分：你感觉减弱了，有一部分原因正是你的系统看到了那些信号，提前做好了准备。",
        "在同一個地方、按同一套習慣反覆用藥，身體會學著提前代償。還沒等劑量生效就開始做出反向調整。這種條件反應確實是耐受的一部分：你感覺減弱了，有一部分原因正是你的系統看到了那些訊號，提前做好了準備。",
    ),
    "Change the setting, lose the bracing": ("换个地方，准备就不在了", "換個地方，準備就不在了"),
    "In a new place, the conditioned push-back doesn't fire, and the same dose hits as if tolerance were lower. Heroin-tolerant rats given a familiar dose in a novel environment died at markedly higher rates than ones dosed in their usual cage. The pharmacology was the same, the conditioning was not (Siegel et al., Science 1982).": (
        "换一个地方，那种条件性的反向调整就不会启动，同样剂量的作用会像耐受更低时那样强。对海洛因已有耐受的大鼠在一个陌生环境下注射惯常剂量，死亡率明显高于在平时笼子里注射的。药理作用是一样的，条件反应不一样（Siegel 等，Science 1982）。",
        "換一個地方，那種條件性的反向調整就不會啟動，同樣劑量的作用會像耐受更低時那樣強。對海洛因已有耐受的大鼠在一個陌生環境下注射慣常劑量，死亡率明顯高於在平時籠子裡注射的。藥理作用是一樣的，條件反應不一樣（Siegel 等，Science 1982）。",
    ),
    "The cues alone can produce the opposite": (
        "光是信号就能引出反向效果",
        "光是訊號就能引出反向效果",
    ),
    "Once the compensatory response is conditioned, presenting the cues without the drug leaves the push-back running unopposed. The result feels like the drug's mirror: a stimulant's familiar setting without the stimulant can produce fatigue, an opioid's without the opioid can produce aches. This is one route into situational withdrawal.": (
        "一旦代偿反应被条件化了，只给信号不给药，反向调整就会在无抵消的情况下运作。感觉就像药效的反面：兴奋剂的熟悉环境里没有兴奋剂，可能会产生疲惫感；阿片类药物的熟悉环境里没有阿片类药物，可能会出现酸痛。这是情境性戒断的一条路径。",
        "一旦代償反應被條件化了，只給訊號不給藥，反向調整就會在無抵消的情況下運作。感覺就像藥效的反面：興奮劑的熟悉環境裡沒有興奮劑，可能會產生疲憊感；鴉片類藥物的熟悉環境裡沒有鴉片類藥物，可能會出現痠痛。這是情境性戒斷的一條路徑。",
    ),
    "Some tolerance only develops if you experience the effect": (
        "有些耐受只有在你体验到那种效果时才会形成",
        "有些耐受只有在你體驗到那種效果時才會形成",
    ),
    "Tolerance to amphetamine's appetite suppression does not build at all unless food is available while intoxicated. The tolerance is an instrumental response, not a receptor count (Carlton & Wolgin 1971). This means tolerance to one effect of a drug can exist while tolerance to another has never started.": (
        "苯丙胺对食欲的抑制，除非在药效期间有食物可吃，否则根本不会形成耐受。这种耐受是一种工具性反应，不是受体数量问题（Carlton & Wolgin 1971）。这意味着对一种药的某个效果可以有耐受，而对另一个效果的耐受可能从未开始。",
        "安非他命對食慾的抑制，除非在藥效期間有食物可吃，否則根本不會形成耐受。這種耐受是一種工具性反應，不是受體數量問題（Carlton & Wolgin 1971）。這意味著對一種藥的某個效果可以有耐受，而對另一個效果的耐受可能從未開始。",
    ),
    "The learned part of tolerance": ("耐受中学习来的部分", "耐受中學習來的部分"),
    "Model boundary": ("模型边界", "模型邊界"),
    "What this number does not include": ("这个数字没有包含的部分", "這個數字沒有包含的部分"),
    "Every layer above is computed from your dose log and the clock. Much of real tolerance is associative: it attaches to the setting, the ritual and the cues around a dose. That is why tolerance in a familiar context can be much higher than in an unfamiliar one, and why the cues without the dose can produce the opposite of the drug's effect. Piru does not record where you were or what you were doing, so treat the shift as a pharmacological estimate, not a total.": (
        "上面所有层级都根据你的剂量记录和时间来计算。真实耐受中有很大一部分是联结性的：它和用药时的地点、仪式、周围的线索绑在一起。这就是为什么熟悉环境下的耐受可以远高于陌生环境，也是为什么同样的线索、没有药物时，身体可以产生药效的反面。Piru 不记录你在哪里、在做什么，所以请把这个数字当作药理学估计，而不是总量。",
        "上面所有層級都根據你的劑量記錄和時間來計算。真實耐受中有很大一部分是聯結性的：它和用藥時的地點、儀式、周圍的線索綁在一起。這就是為什麼熟悉環境下的耐受可以遠高於陌生環境，也是為什麼同樣的線索、沒有藥物時，身體可以產生藥效的反面。Piru 不記錄你在哪裡、在做什麼，所以請把這個數字當作藥理學估計，而不是總量。",
    ),
    "Real tolerance that drops after a break or a change of setting, which is exactly what makes returning to an old dose dangerous.": (
        "实打实的耐受，停一阵子或换了环境就会掉，这正是为什么回到以前的剂量会很危险。",
        "實打實的耐受，停一陣子或換了環境就會掉，這正是為什麼回到以前的劑量會很危險。",
    ),
    "Builds its own tolerance, and can also slow opioid tolerance when taken together.": (
        "自己会形成耐受，和阿片一起用时，还能减慢阿片耐受的形成。",
        "自己會形成耐受，和鴉片一起用時，還能減慢鴉片耐受的形成。",
    ),
    "Clean, predictable tolerance: the caffeine case.": (
        "干净、好预测的耐受：咖啡因就是这种。",
        "乾淨、好預測的耐受：咖啡因就是這種。",
    ),
    "Mostly fast receptor desensitization that recovers between uses rather than a lasting change.": (
        "主要是受体的快速脱敏，在两次使用之间就会恢复，而不是一种持久的变化。",
        "主要是受體的快速去敏感化，在兩次使用之間就會恢復，而不是一種持久的變化。",
    ),
    "Generic class-default kinetics at the lowest confidence.": (
        "采用通用的类别默认动力学，可信度最低。",
        "採用通用的類別預設動力學，可信度最低。",
    ),
    "Can't predict yet": ("还无法预测", "還無法預測"),
    "no tolerance": ("没耐受", "沒耐受"),
    "acute": ("急性", "急性"),
    "deep": ("深层", "深層"),
    "synthesis": ("合成", "合成"),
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
    "Your weight": ("你的体重", "你的體重"),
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
    "All effects": ("全部效应", "全部效應"),
    "All effects (%lld)": ("全部效应（%lld）", "全部效應（%lld）"),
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
    "Databases": ("数据库", "資料庫"),
    # RC taxonomy, the Other bucket, the limited-data badge
    "Other / Miscellaneous": ("其他 / 杂项", "其他 / 雜項"),
    "Everything that doesn't fit a class above.": (
        "不属于以上任何类别的物质。",
        "不屬於以上任何類別的物質。",
    ),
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
    "Everyday substances, by the names most people know.": (
        "日常物质，以大多数人熟知的名称呈现。",
        "日常物質，以大多數人熟知的名稱呈現。",
    ),
    "Energy, focus, and wakefulness.": ("提升精力、专注与清醒。", "提升精力、專注與清醒。"),
    "Warmth, empathy, and emotional openness.": (
        "温暖、共情与情感开放。",
        "溫暖、共情與情感開放。",
    ),
    "Alter perception, thought, and sense of reality.": (
        "改变知觉、思维与现实感。",
        "改變知覺、思維與現實感。",
    ),
    "Relaxation, euphoria, and altered senses.": (
        "放松、欣快与感官改变。",
        "放鬆、欣快與感官改變。",
    ),
    "Pain relief, euphoria, and sedation.": ("镇痛、欣快与镇静。", "鎮痛、欣快與鎮靜。"),
    "Calm and slow the central nervous system.": (
        "平静并减缓中枢神经系统。",
        "平靜並減緩中樞神經系統。",
    ),
    "GLP-1, healing, and research peptides.": (
        "GLP-1、修复与研究类肽。",
        "GLP-1、修復與研究類肽。",
    ),
    "Mood, psychiatric, and cognitive medications.": (
        "情绪、精神与认知类药物。",
        "情緒、精神與認知類藥物。",
    ),
    "Vitamins, minerals, and nutrients.": ("维生素、矿物质与营养素。", "維生素、礦物質與營養素。"),
    "Novel and lesser-characterized compounds.": (
        "新型且研究较少的化合物。",
        "新型且研究較少的化合物。",
    ),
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
    "Non-opioid pain relief: NSAIDs, paracetamol.": (
        "非阿片类镇痛：NSAID、对乙酰氨基酚。",
        "非鴉片類鎮痛：NSAID、乙醯胺酚。",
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
    "Inhalers, decongestants, and cough.": (
        "吸入剂、减充血剂与止咳药。",
        "吸入劑、減充血劑與止咳藥。",
    ),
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
    "Used by %@": ("已用于 %@", "已用於 %@"),
    "Progress": ("进度", "進度"),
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
    "Starts at %@, fading toward none.": (
        "从 %@ 开始，逐渐消退至无。",
        "從 %@ 開始，逐漸消退至無。",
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
    "Dopamine–serotonin lean": ("多巴胺–血清素倾向", "多巴胺–血清素傾向"),
    "About this section": ("关于此部分", "關於此部分"),
    # Quick-log morphing dock and Daily routine card
    "Add another…": ("再添加一个…", "再新增一個…"),
    "≈%@ %@ active · %@ ago · %@ left": (
        "体内约 %1$@ %2$@ · %3$@前 · 剩 %4$@",
        "體內約 %1$@ %2$@ · %3$@前 · 剩 %4$@",
    ),
    "≈%@ %@ active · %@ ago": ("体内约 %1$@ %2$@ · %3$@前", "體內約 %1$@ %2$@ · %3$@前"),
    "Create custom substance": ("创建自定义物质", "建立自訂物質"),
    # Combination products (custom-substance editor, quick-log search, journal).
    "Type": ("类型", "類型"),
    "Compound": ("单一成分", "單一成分"),
    "Combination": ("复方", "複方"),
    "Product name (e.g. Co-codamol)": ("产品名称（如 Co-codamol）", "產品名稱（如 Co-codamol）"),
    "Components": ("成分", "成分"),
    "Component": ("成分", "成分"),
    "Add Component": ("添加成分", "新增成分"),
    "Amount per %@": ("每%@的用量", "每%@的用量"),
    "per %@": ("每%@", "每%@"),
    "%@ · per %@": ("%@ · 每%@", "%@ · 每%@"),
    "Part of %@": ("%@ 的一部分", "%@ 的一部分"),
    # Liquid combination products, logged by volume.
    "Measured": ("计量方式", "計量方式"),
    "Volume of %@": ("%@ 的容量", "%@ 的容量"),
    "Part of %@ · %@ mL": ("%@ 的一部分 · %@ mL", "%@ 的一部分 · %@ mL"),
    "Leave empty to log the dose with its amount unknown. For a combination product, the number of units taken, or the volume in mL for a liquid.": (
        "留空则以用量未知记录这份剂量。对于复方制剂，填写服用的单位数；液体则填写毫升数。",
        "留空則以用量未知記錄這份劑量。對於複方製劑，填寫服用的單位數；液體則填寫毫升數。",
    ),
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
    '"%@" already names a substance. Choose another name for this product.': (
        "“%@”已是一种物质的名称。请为这个制剂另取一个名字。",
        "「%@」已是一種物質的名稱。請為這個製劑另取一個名字。",
    ),
    "Single compound": ("单一成分", "單一成分"),
    "Compounded": ("复方", "複方"),
    "Solid": ("固体", "固體"),
    "Logged as a whole: one pick records each component.": (
        "整体记录：选一次即记录每种成分。",
        "整體記錄：選一次即記錄每種成分。",
    ),
    "Your Products": ("你的制剂", "你的製劑"),
    "Products you made, ready to add as a med.": (
        "你创建的制剂，可添加为用药。",
        "你建立的製劑，可加入為用藥。",
    ),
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
    "No Substances Yet": ("暂无物质", "暫無物質"),
    "Colors appear here after you log your first entry. Tap one to change it.": (
        "添加第一条记录后，配色会显示在这里。轻点即可更改。",
        "新增第一筆記錄後，配色會顯示在這裡。點一下即可變更。",
    ),
    "Substances you create or personalize appear here. You can also create them from the Quick Log search.": (
        "你创建或个性化的物质会显示在这里。你也可以在快捷记录搜索中创建它们。",
        "你建立或個人化的物質會顯示在這裡。你也可以在快捷記錄搜尋中建立它們。",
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
    "Nowhere to Move": ("无处可移", "無處可移"),
    "This is the only session.": (
        "这是唯一的场次。",
        "這是唯一的場次。",
    ),
    "Move": ("移动", "移動"),
    "Set Time": ("设置时间", "設定時間"),
    "New time on %@": ("%@ 的新时间", "%@ 的新時間"),
    "%@ is logged on a different day. Pick a time within this session's day so the session stays a single day.": (
        "%@ 记录于另一天。请在本场所在的当天选择一个时间，使其保持在同一天内。",
        "%@ 記錄於另一天。請在本場所在的當天選擇一個時間，使其保持在同一天內。",
    ),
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
    "Data & Backup": ("数据与备份", "資料與備份"),
    "iCloud Backup": ("iCloud 备份", "iCloud 備份"),
    "Encrypted Backup…": ("加密备份…", "加密備份…"),
    "Passphrase-protected. Save or send it anywhere": (
        "由口令保护。可保存或发送到任何地方",
        "由通行碼保護。可儲存或傳送到任何地方",
    ),
    "From your automatic iCloud backups": (
        "来自你的自动 iCloud 备份",
        "來自你的自動 iCloud 備份",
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
    "Checking for recoverable copies…": ("正在检查可恢复的副本…", "正在檢查可還原的副本…"),
    "Couldn't Prepare Logs": ("无法准备日志", "無法準備記錄檔"),
    "Couldn't prepare the diagnostics file.": ("无法准备诊断文件。", "無法準備診斷檔案。"),
    "Custom Colors": ("自定义颜色", "自訂顏色"),
    "Daily Medications": ("每日用药", "每日用藥"),
    "Export & Import": ("导出与导入", "匯出與匯入"),
    "Export…": ("导出…", "匯出…"),
    "Generated by Piru · piruapp.com": (
        "由 Piru 生成 · piruapp.com",
        "由 Piru 產生 · piruapp.com",
    ),
    "No recoverable copies on this device.": (
        "此设备上没有可恢复的副本。",
        "此裝置上沒有可還原的副本。",
    ),
    "On This Device": ("在此设备上", "在此裝置上"),
    "Piru couldn't open your journal this time, so it's running with temporary storage. **Nothing has been deleted.** Your doses and sessions are safe on this device and a future update will restore them automatically.\n\nSending the logs helps us ship that fix faster. They describe the storage problem only, never your dose data.": (
        "Piru 这次未能打开你的日记，目前正以临时存储运行。**没有任何数据被删除。**你的剂量和场次仍安全保存在这台设备上，未来的更新会自动恢复它们。\n\n发送日志能帮助我们更快推出修复。日志只描述存储问题本身，绝不包含你的剂量数据。",
        "Piru 這次未能開啟你的日記，目前正以暫時儲存空間執行。**沒有任何資料被刪除。**你的劑量和場次仍安全保存在這部裝置上，未來的更新會自動還原它們。\n\n傳送記錄檔能幫助我們更快推出修正。記錄檔只描述儲存問題本身，絕不包含你的劑量資料。",
    ),
    "Quick-Log Shortcuts": (
        "快捷记录快捷项",
        "快捷記錄快捷項目",
    ),
    "Recoverable Copies": ("可恢复的副本", "可還原的副本"),
    "Recovered Data": ("恢复的数据", "還原的資料"),
    "Restore This Copy?": ("恢复此副本？", "還原此副本？"),
    "Restored": ("已恢复", "已還原"),
    "Saved Copy": ("已保存的副本", "已儲存的副本"),
    "Send Logs to Developer": ("向开发者发送日志", "傳送記錄檔給開發者"),
    "Sessions": (
        "场次",
        "場次",
    ),
    "Store Size": ("存储大小", "儲存空間大小"),
    "Summary": ("摘要", "摘要"),
    "This replaces your current data with the %@ in this copy. A snapshot of your current data is taken first, so it's reversible. Restart Piru afterwards to load it.": (
        "这将用此副本中的 %@ 替换你当前的数据。替换前会先为当前数据创建快照，因此可以撤销。之后请重新启动 Piru 以加载。",
        "這會用此副本中的 %@ 取代你目前的資料。取代前會先為目前資料建立快照，因此可以復原。之後請重新啟動 Piru 以載入。",
    ),
    "unknown date": ("未知日期", "未知日期"),
    "unreadable": ("无法读取", "無法讀取"),
    "When on, Piru encrypts your journal and saves it to your private iCloud Drive each time you leave the app. The key is stored only in your iCloud Keychain, so it's end-to-end encrypted: **neither Apple nor Piru can read it**. It restores on your other devices signed in to the same Apple Account.": (
        "开启后，每次你离开 App 时，Piru 都会加密你的日记并保存到你的私人 iCloud 云盘。密钥只存储在你的 iCloud 钥匙串中，因此是端到端加密：**Apple 和 Piru 都无法读取**。它会在登录同一 Apple 账户的其他设备上自动恢复。",
        "開啟後，每次你離開 App 時，Piru 都會加密你的日記並儲存到你的私人 iCloud 雲碟。金鑰只儲存在你的 iCloud 鑰匙圈中，因此是端對端加密：**Apple 和 Piru 都無法讀取**。它會在登入同一 Apple 帳號的其他裝置上自動還原。",
    ),
    "Your Data Is Safe": ("你的数据是安全的", "你的資料是安全的"),
    "Your data was restored. Please force-quit and reopen Piru to load it.": (
        "你的数据已恢复。请强制退出并重新打开 Piru 以加载。",
        "你的資料已還原。請強制結束並重新開啟 Piru 以載入。",
    ),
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
    "Select": ("选择", "選擇"),
    "Remove from Quick Log": (
        "从快捷记录中移除",
        "從快捷記錄中移除",
    ),
    "Expand Session Graph": (
        "展开场次图表",
        "展開場次圖表",
    ),
    "Always show the full-height timeline. When off, graphs start compact and expand from the graph menu.": (
        "始终显示全高时间线。关闭后图表以紧凑模式显示，可从图表菜单展开。",
        "始終顯示全高時間軸。關閉後圖表以精簡模式顯示，可從圖表選單展開。",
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
    "Effects ended": ("效果已结束", "效果已結束"),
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
    "Next in rotation": ("下一个轮换部位", "下一個輪換部位"),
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
    "Biweekly": ("两周一次", "兩週一次"),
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
    "Search entries...": ("搜索记录…", "搜尋記錄…"),
    "Search substances...": ("搜索物质…", "搜尋物質…"),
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
    "Browse by class": ("按类别浏览", "按類別瀏覽"),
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
    "Reset to Defaults": ("恢复默认", "恢復預設"),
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
    "Live Activity": ("实时活动", "即時動態"),
    "Timeline": ("时间轴", "時間軸"),
    "Day Starts At": ("一天起始时间", "一天起始時間"),
    "Sources": ("数据来源", "資料來源"),
    "Import Data": ("导入数据", "匯入資料"),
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
    "All categories": ("全部类别", "全部類別"),
    "Frequency": ("频次", "頻次"),
    "Notes": ("备注", "備註"),
    "Tags": ("标签", "標籤"),
    "Name": ("名称", "名稱"),
    "Color": ("颜色", "顏色"),
    "Time": ("时间", "時間"),
    "Date": ("日期", "日期"),
    "Date & Time": ("日期与时间", "日期與時間"),
    "Time Range": ("时间范围", "時間範圍"),
    "Time of Day": ("时段", "時段"),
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
    "What is this?": ("这是什么？", "這是什麼？"),
    "From": ("从", "從"),
    "To": ("到", "到"),
    "min": ("最小", "最小"),
    "max": ("最大", "最大"),
    # Onboarding
    "Welcome to Piru": ("欢迎使用 Piru", "歡迎使用 Piru"),
    "Get Started": ("开始使用", "開始使用"),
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
    "Frequently used": ("常用", "常用"),
    "Favorite": ("收藏", "收藏"),
    "Unfavorite": ("取消收藏", "取消收藏"),
    "Favorites": ("收藏", "收藏"),
    "Relevant to you": (
        "与你相关",
        "與你相關",
    ),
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
    "Casual": ("休闲", "休閒"),
    "Curious": ("好奇", "好奇"),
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
    "Bliss": ("极乐", "極樂"),
    "Low": ("低", "低"),
    "Expand Graph": ("展开图表", "展開圖表"),
    "Shrink Graph": ("收起图表", "收起圖表"),
    "bpm": ("次/分", "次/分"),
    "mmHg": ("mmHg", "mmHg"),
    "Tags: %@": ("标签：%@", "標籤：%@"),
    # Database & Settings
    "Substance Database": ("物质数据库", "物質資料庫"),
    # Prescriptions / Daily Doses
    "Prescriptions": ("处方", "處方"),
    "Current Medications": ("目前用药", "目前用藥"),
    "Reminders": ("提醒", "提醒"),
    "Schedule": ("计划", "排程"),
    "Starting from": ("开始日期", "開始日期"),
    # Form
    "Unit (e.g. mg, ml, µg)": ("单位（如 mg、ml、µg）", "單位（如 mg、ml、µg）"),
    "Custom duration": ("自定义时长", "自訂時長"),
    "Custom half-life": ("自定义半衰期", "自訂半衰期"),
    "Use Custom Half-Life": ("使用自定义半衰期", "使用自訂半衰期"),
    "Dosing Defaults": ("剂量默认值", "劑量預設值"),
    "Dose Reference": ("剂量参考", "劑量參考"),
    "Custom substance (no dose data)": ("自定义物质（无剂量数据）", "自訂物質（無劑量資料）"),
    "Optional notes about this substance for your reference.": (
        "关于此物质的可选备注，供你参考。",
        "關於此物質的可選備註，供你參考。",
    ),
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
    "You've been going for over %lld hours. Try to wind down: dim the lights, put the phone away, and let yourself sleep.": (
        "你已持续超过 %lld 小时。试着放松：调暗灯光、放下手机，让自己入睡。",
        "你已持續超過 %lld 小時。試著放鬆：調暗燈光、放下手機，讓自己入睡。",
    ),
    "It's been a long session. Your body and brain need sleep to recover. Try to wind down.": (
        "这一场已经持续了很长时间。你的身体和大脑需要睡眠来恢复。试着放松一下。",
        "這一場已經持續了很長時間。你的身體和大腦需要睡眠來恢復。試著放鬆一下。",
    ),
    "Effects should start within %lld-%lld minutes.": (
        "效果应在 %lld 至 %lld 分钟内出现。",
        "效果應在 %lld 至 %lld 分鐘內出現。",
    ),
    # Comedown messages
    # Cumulative tips
    "Hydrate, eat, and try to get some sleep. Your heart has been working hard.": (
        "补水、吃饭并尝试入睡。你的心脏一直在努力工作。",
        "補水、吃飯並嘗試入睡。你的心臟一直在努力工作。",
    ),
    "High cumulative benzo doses impair memory and coordination. Stay somewhere safe.": (
        "苯二氮䓬累积剂量较高会损害记忆和协调能力。留在安全的地方。",
        "苯二氮平累積劑量較高會損害記憶和協調能力。留在安全的地方。",
    ),
    "Stay somewhere safe. Don't drive. Your coordination and judgment are affected.": (
        "留在安全的地方。不要开车。你的协调能力和判断力受到影响。",
        "留在安全的地方。不要開車。你的協調能力和判斷力受到影響。",
    ),
    "Take it easy. Hydrate, eat, and rest.": (
        "放轻松。补水、吃饭、休息。",
        "放輕鬆。補水、吃飯、休息。",
    ),
    # File operations
    "Couldn't access the selected file.": ("无法访问所选文件。", "無法存取所選檔案。"),
    # Interactions
    "Interaction Timeline": ("相互作用时间轴", "交互作用時間軸"),
    "Interaction Warning": ("相互作用警告", "交互作用警告"),
    "1 Interaction Found": ("发现 1 个相互作用", "發現 1 個相互作用"),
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
    "Computed from the molecular structure (PubChem, NPS-DataHub) rather than measured in a lab.": (
        "由分子结构计算得出（PubChem、NPS-DataHub），非实验室实测值。",
        "由分子結構計算得出（PubChem、NPS-DataHub），非實驗室實測值。",
    ),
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
    "Common misconceptions": ("常见误解", "常見誤解"),
    "Combinations": ("组合", "組合"),
    "Water & heat": ("水分与温度", "水分與溫度"),
    "Danger": ("危险", "危險"),
    "Guideline: %@": ("指南：%@", "指南：%@"),
    "For the curious": ("给好奇的你", "給好奇的你"),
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
    "%lld with half-life data": ("%lld 个有半衰期数据", "%lld 個有半衰期資料"),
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
    "Your body turns %@ into %@, which is active too.": (
        "身体会将 %1$@ 转化为 %2$@，后者同样具有活性。",
        "身體會將 %1$@ 轉化為 %2$@，後者同樣具有活性。",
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
    "Tramadol is itself a weak opioid that also raises serotonin and noradrenaline. Most of the opioid effect people feel comes from this metabolite, and how much you make of it depends on a CYP2D6 gene, so the same dose can be a real opioid for one person and almost none for another.": (
        "曲马多本身是一种弱阿片类药物，同时也会升高血清素和去甲肾上腺素。大多数人感受到的阿片效应来自这个代谢物，而生成量取决于 CYP2D6 基因，因此同样的剂量对一些人来说是真正的阿片效应，对另一些人则几乎没有。",
        "曲馬多本身是一種弱鴉片類藥物，同時也會升高血清素和正腎上腺素。大多數人感受到的鴉片效應來自這個代謝物，而生成量取決於 CYP2D6 基因，因此同樣的劑量對一些人來說是真正的鴉片效應，對另一些人則幾乎沒有。",
    ),
    "mCPP acts on serotonin in a different way than trazodone. It tends to feel activating or anxious rather than sedating, which is part of why trazodone's later hours can feel unlike its calm onset.": (
        "mCPP 以不同于曲唑酮的方式作用于血清素。它倾向于产生激活感或焦虑感，而非镇静，这是曲唑酮后半段感受可能与平静的起效阶段不同的部分原因。",
        "mCPP 以不同於曲唑酮的方式作用於血清素。它傾向於產生亢奮感或焦慮感，而非鎮靜，這是曲唑酮後半段感受可能與平靜的起效階段不同的部分原因。",
    ),
    "Noribogaine is long-lived and acts differently from ibogaine. It leans more on serotonin reuptake and κ-opioid signaling, and it is a large part of the extended after-effect rather than a continuation of the peak.": (
        "去甲伊博加因半衰期长，作用方式与伊博加因不同。它更依赖血清素再摄取和 κ-阿片信号传导，构成延长后效应的重要部分，而非高峰期的延续。",
        "去甲伊博加因半衰期長，作用方式與伊博加因不同。它更依賴血清素再攝取和 κ-鴉片訊號傳導，構成延長後效應的重要部分，而非高峰期的延續。",
    ),
    "Normeperidine is a stimulating metabolite, not a painkiller. It builds up with repeated or high doses and lowers the seizure threshold, which is why meperidine isn't used for long-term pain.": (
        "去甲哌替啶是一种兴奋性代谢物，不是止痛药。它在反复或大剂量使用时蓄积，降低癫痫发作阈值，这就是哌替啶不用于长期镇痛的原因。",
        "去甲哌替啶是一種興奮性代謝物，不是止痛藥。它在反覆或大劑量使用時蓄積，降低癲癇發作閾值，這就是哌替啶不用於長期鎮痛的原因。",
    ),
    "Dextrorphan blocks NMDA receptors more strongly than DXM itself does. It's the more dissociative species, and the main reason the character shifts at higher doses rather than simply lasting longer.": (
        "右啡烷对 NMDA 受体的阻断作用强于右美沙芬本身。它是更具解离性的活性种，也是高剂量时体验特征转变而非仅仅持续更久的主要原因。",
        "右啡烷對 NMDA 受體的阻斷作用強於右美沙芬本身。它是更具解離性的活性種，也是高劑量時體驗特徵轉變而非僅僅持續更久的主要原因。",
    ),
    "Meprobamate is a long-lived, barbiturate-like sedative in its own right. It acts more like a classic downer than carisoprodol, and much of the sedation and the dependence potential come from it rather than the parent.": (
        "美普罗巴酯本身就是一种长效的类巴比妥镇静剂。它比卡立普多更像经典的镇静药物，大部分镇静作用和依赖潜力来自于它而非母体药物。",
        "美普羅巴酯本身就是一種長效的類巴比妥鎮靜劑。它比卡立普多更像經典的鎮靜藥物，大部分鎮靜作用和依賴潛力來自於它而非母體藥物。",
    ),
    "Nortriptyline is a marketed antidepressant in its own right and leans more on noradrenaline than amitriptyline, so it feels more activating than the parent.": (
        "去甲替林本身就是一种上市的抗抑郁药，比阿米替林更偏向去甲肾上腺素，因此感觉比母体药物更具激活性。",
        "去甲替林本身就是一種上市的抗憂鬱藥，比阿米替林更偏向正腎上腺素，因此感覺比母體藥物更具活化性。",
    ),
    "Desipramine is a marketed antidepressant in its own right, and more noradrenergic than imipramine. As it forms, the effect shifts toward the more activating end.": (
        "地昔帕明本身就是一种上市的抗抑郁药，比丙咪嗪更偏向去甲肾上腺素能。随着它的生成，效应向更具激活性的方向转移。",
        "地昔帕明本身就是一種上市的抗憂鬱藥，比丙咪嗪更偏向正腎上腺素能。隨著它的生成，效應向更具活化性的方向轉移。",
    ),
    "The desmethyl metabolite shifts clomipramine's strongly serotonergic action toward noradrenaline, so the two don't act quite alike. The balance moves as the metabolite accumulates.": (
        "去甲基代谢物将氯丙咪嗪强烈的血清素能作用向去甲肾上腺素方向转移，因此两者的作用并不完全相同。随着代谢物蓄积，平衡发生变化。",
        "去甲基代謝物將氯丙咪嗪強烈的血清素能作用向正腎上腺素方向轉移，因此兩者的作用並不完全相同。隨著代謝物蓄積，平衡發生變化。",
    ),
    "Norquetiapine adds noradrenaline reuptake inhibition and antidepressant-like activity, which quetiapine largely lacks, so it brings a different character than the parent's sedation.": (
        "去甲喹硫平增加了去甲肾上腺素再摄取抑制和抗抑郁样活性，这些是喹硫平基本不具备的，因此它带来的特征不同于母体药物的镇静作用。",
        "去甲喹硫平增加了正腎上腺素再攝取抑制和抗憂鬱樣活性，這些是喹硫平基本不具備的，因此它帶來的特徵不同於母體藥物的鎮靜作用。",
    ),
    "This metabolite (HNK) barely touches the NMDA receptor ketamine acts on. It's studied for a separate, non-dissociative antidepressant effect, so it isn't simply ketamine continuing.": (
        "这种代谢物（HNK）几乎不作用于氯胺酮所靶向的 NMDA 受体。它被研究的是一种独立的、非解离性的抗抑郁效应，因此并非氯胺酮效果的简单延续。",
        "這種代謝物（HNK）幾乎不作用於氯胺酮所靶向的 NMDA 受體。它被研究的是一種獨立的、非解離性的抗憂鬱效應，因此並非氯胺酮效果的簡單延續。",
    ),
    "Norbuprenorphine acts differently from buprenorphine. It behaves more like a full opioid agonist and contributes to respiratory effects, which buprenorphine's own ceiling doesn't fully predict.": (
        "去甲丁丙诺啡的作用方式不同于丁丙诺啡。它更像完全阿片激动剂，对呼吸抑制有贡献，而丁丙诺啡自身的天花板效应并不能完全预测这一点。",
        "去甲丁基原啡因的作用方式不同於丁基原啡因。它更像完全鴉片促效劑，對呼吸抑制有貢獻，而丁基原啡因自身的封頂效應並不能完全預測這一點。",
    ),
    "Cetirizine, a common non-drowsy antihistamine, is hydroxyzine's main metabolite. It's far less sedating, so hydroxyzine's calming effect gives way to a plainer antihistamine as it converts.": (
        "西替利嗪是一种常见的非嗜睡抗组胺药，也是羟嗪的主要代谢物。它的镇静作用弱得多，因此随着转化，羟嗪的镇静效果逐渐让位于单纯的抗组胺作用。",
        "西替利嗪是一種常見的非嗜睡抗組織胺藥，也是羥嗪的主要代謝物。它的鎮靜作用弱得多，因此隨著轉化，羥嗪的鎮靜效果逐漸讓位於單純的抗組織胺作用。",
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
    "Add per-phase timing so this substance gets a Live-Activity timeline like library substances.": (
        "添加分阶段计时，让此物质拥有与库中物质一样的实时活动时间轴。",
        "新增分階段計時，讓此物質擁有與庫中物質一樣的即時動態時間軸。",
    ),
    "Minutes for each phase. Leave a phase blank to skip it; the timeline will interpolate from what you provide.": (
        "每个阶段的分钟数。留空可跳过；时间轴会根据你提供的数据进行插值。",
        "每個階段的分鐘數。留空可跳過；時間軸會根據你提供的資料進行插值。",
    ),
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
    "Take a deep breath.": ("深呼吸。", "深呼吸。"),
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
    "Recovery tips": ("恢复提示", "恢復提示"),
    "Recovery Tips": ("恢复提示", "恢復提示"),
    "Total in Your Body": ("体内总量", "體內總量"),
    # Dose detail: session language.
    "In Your Body": (
        "体内",
        "體內",
    ),
    "Part of Session": (
        "所属场次",
        "所屬場次",
    ),
    "About %@ (%@)": ("关于%1$@（%2$@）", "關於%1$@（%2$@）"),
    "with %@": ("同服 %@", "同服 %@"),
    "+ %lld more": ("还有 %lld 条", "還有 %lld 筆"),
    "Effects ended ~%@": ("效果已于 ~%@ 结束", "效果已於 ~%@ 結束"),
    "Effects ended ~%@ · cleared ~%@": (
        "效果已于 ~%1$@ 结束 · 约 %2$@ 清除",
        "效果已於 ~%1$@ 結束 · 約 %2$@ 清除",
    ),
    "Universal recovery basics": ("通用恢复基础", "通用恢復基礎"),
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
    "Music you know well is one of the most powerful grounding tools, especially during a psychedelic experience.": (
        "你熟悉的音乐是最强大的稳定工具之一，尤其是在迷幻体验期间。",
        "你熟悉的音樂是最強大的穩定工具之一，尤其是在迷幻體驗期間。",
    ),
    "Call a friend or family member": ("打电话给朋友或家人", "打電話給朋友或家人"),
    "Someone who knows you can help more than you’d expect. You don’t have to explain everything. Just hearing a familiar voice helps.": (
        "了解你的人比你想象的更能提供帮助。你不必解释一切。只是听到熟悉的声音就有帮助。",
        "了解你的人比你想像的更能提供幫助。你不必解釋一切。只是聽到熟悉的聲音就有幫助。",
    ),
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
    "Life-threatening respiratory depression. This combination is a leading cause of overdose death.": (
        "危及生命的呼吸抑制。此组合是过量致死的主要原因。",
        "危及生命的呼吸抑制。此組合是過量致死的主要原因。",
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
    "Severe respiratory depression and loss of consciousness.": (
        "严重呼吸抑制和意识丧失。",
        "嚴重呼吸抑制和意識喪失。",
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
    "Enhanced CNS depression. Risk of respiratory depression and death.": (
        "加重的中枢抑制。有呼吸抑制和死亡的风险。",
        "加重的中樞抑制。有呼吸抑制和死亡的風險。",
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
    "Per day": ("每日", "每日"),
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
    "Talk to someone you trust. Connection helps more than isolation.": (
        "和你信任的人聊聊。联结比孤立更有帮助。",
        "和你信任的人聊聊。聯結比孤立更有幫助。",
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
    "Eat something grounding: warm food, fruit, or anything that sounds appealing.": (
        "吃些让人安定的东西：温热的食物、水果或任何想吃的。",
        "吃些讓人安定的東西：溫熱的食物、水果或任何想吃的。",
    ),
    "Drink water. Wrap up in something comfortable.": (
        "喝水。裹上舒适的衣物。",
        "喝水。裹上舒適的衣物。",
    ),
    "Write down anything meaningful before the details fade.": (
        "在细节消失前记下任何有意义的内容。",
        "在細節消失前記下任何有意義的內容。",
    ),
    "Nature, art, or quiet music can help you process gently.": (
        "大自然、艺术或宁静的音乐能温柔地帮助你消化。",
        "大自然、藝術或寧靜的音樂能溫柔地幫助你消化。",
    ),
    "Don't make big life decisions based on acute revelations. Wait a week.": (
        "不要根据当下的顿悟做出重大人生决定。等一周再说。",
        "不要根據當下的頓悟做出重大人生決定。等一週再說。",
    ),
    "Skip intense or crowded environments until you feel grounded.": (
        "在感到稳定前，避开激烈或拥挤的环境。",
        "在感到穩定前，避開激烈或擁擠的環境。",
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
    "Gentle sensory input (music, soft textures) can help you reconnect.": (
        "温和的感官输入（音乐、柔软质感）有助于重新连结。",
        "溫和的感官輸入（音樂、柔軟質感）有助於重新連結。",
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
    "Light activity like walking helps burn off anxious energy.": (
        "散步等轻度活动有助于消耗焦虑的能量。",
        "散步等輕度活動有助於消耗焦慮的能量。",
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
    "Avoid greasy, heavy food. It sounds good but often makes nausea worse.": (
        "避免油腻、难消化的食物。虽然看着诱人，但常会让恶心更严重。",
        "避免油膩、難消化的食物。雖然看著誘人，但常會讓噁心更嚴重。",
    ),
    # Comedown guide — Cannabinoid
    "Appetite changes and sleep disruption are common after heavy sessions.": (
        "大量使用后，食欲变化和睡眠紊乱很常见。",
        "大量使用後，食慾變化和睡眠紊亂很常見。",
    ),
    "A change of scenery, even a different room, can shift your headspace.": (
        "换个环境，即使只是换到另一个房间，也可以改变心境。",
        "換個環境，即使只是換到另一個房間，也可以改變心境。",
    ),
    "If you feel spacey, grounding exercises: name 5 things you can see, 4 you can touch.": (
        "如果感觉飘忽，做稳定练习：说出 5 件你能看见的、4 件能触摸的。",
        "如果感覺飄忽，做穩定練習：說出 5 件你能看見的、4 件能觸摸的。",
    ),
    "Skip intense social obligations if you're not feeling up to it.": (
        "如果状态不佳，跳过繁重的社交义务。",
        "如果狀態不佳，跳過繁重的社交義務。",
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
    "Show a Live Activity on your Lock Screen when tracking starts. You can also start one from any session.": (
        "开始追踪时在锁定屏幕上显示实时活动。也可以从任何场次中启动。",
        "開始追蹤時在鎖定畫面上顯示即時動態。也可以從任何場次中啟動。",
    ),
    # Form fields / Pickers
    "Select at least one day.": ("请至少选择一天。", "請至少選擇一天。"),
    # Cumulative
    "Heads up: %@%@ %@ today": (
        "提醒：今日 %@%@ %@",
        "提醒：今日 %@%@ %@",
    ),
    "That's a high cumulative dose. %@": ("这是较高的累积剂量。%@", "這是較高的累積劑量。%@"),
    # Tags
    "Add tag...": ("添加标签…", "新增標籤…"),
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
    "%@ %@ total · est. ~%lld%% remaining": (
        "总计 %@ %@ · 预计剩约 %lld%%",
        "總計 %@ %@ · 預計剩約 %lld%%",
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
    "Emergency: 911": ("紧急情况：911", "緊急情況：911"),
    "Poison Control: 1-800-222-1222": (
        "中毒控制中心：1-800-222-1222",
        "中毒控制中心：1-800-222-1222",
    ),
    "Crisis Lifeline: 988": ("危机生命线：988", "危機生命線：988"),
    "Crisis Text: HOME to 741741": (
        "危机短信：发送 HOME 至 741741",
        "危機簡訊：傳送 HOME 至 741741",
    ),
    "Call 911 (US) or your local emergency number": (
        "拨打 911（美国）或当地紧急电话",
        "撥打 911（美國）或當地緊急電話",
    ),
    "1-800-222-1222 (US)": ("1-800-222-1222（美国）", "1-800-222-1222（美國）"),
    "988 Suicide & Crisis Lifeline": ("988 自杀与危机生命线", "988 自殺與危機生命線"),
    "Call or text 988": ("拨打或发送短信至 988", "撥打或傳送簡訊至 988"),
    "Text HOME to 741741": ("发送 HOME 至 741741", "傳送 HOME 至 741741"),
    "1-800-662-4357 · Free, confidential, 24/7": (
        "1-800-662-4357 · 免费、保密、全天候",
        "1-800-662-4357 · 免費、保密、全天候",
    ),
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
    "What the members of a family share": ("同类药物的共同之处", "同類藥物的共同之處"),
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
    "GABAergics & gabapentinoids: GHB, pregabalin, phenibut.": (
        "GABA能药物与加巴喷丁类：GHB、普瑞巴林、苯尼布特。",
        "GABA能藥物與加巴噴丁類：GHB、普瑞巴林、苯尼布特。",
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
    "Opens month picker": ("打开月份选择器", "開啟月份選擇器"),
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
    "Stack From": ("拆分阈值", "拆分閾值"),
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
    "11-OH-THC (edibles)": ("11-OH-THC（食用大麻）", "11-OH-THC（食用大麻）"),
    "Swallowed THC passes through your liver first, which turns much of it into 11-hydroxy-THC, an active by-product that reaches the brain more easily and binds the CB1 receptor far more strongly than THC itself. That's why an edible tends to feel stronger, milligram for milligram, than the same amount smoked.": (
        "口服的 THC 会先经过肝脏，其中大部分被转化为 11-羟基-THC，一种活性代谢物，它更容易进入大脑，并且与 CB1 受体的结合远比 THC 本身更强。这就是为什么按毫克计算，食用大麻通常比吸食同等剂量感觉更强。",
        "口服的 THC 會先經過肝臟，其中大部分被轉化為 11-羥基-THC，一種活性代謝物，它更容易進入大腦，並且與 CB1 受體的結合遠比 THC 本身更強。這就是為什麼按毫克計算，食用大麻通常比吸食同等劑量感覺更強。",
    ),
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
    "Your ALDH2 variant clears acetaldehyde (the first, toxic by-product of alcohol) slowly, so it builds up and lingers. That build-up *is* the flush, racing heart, and nausea, and it's a Group 1 carcinogen (IARC): for flush-reactive drinkers each drink carries more long-term throat and esophageal cancer risk. Less alcohol means less acetaldehyde. There's no amount that clears as cleanly as it does for others.": (
        "你的 ALDH2 变异清除乙醛（酒精的第一个毒性副产物）的速度很慢，因此它会堆积并滞留。这种堆积正是脸红、心跳加快和恶心的原因，而乙醛是一级致癌物（IARC）：对喝酒会脸红的人来说，每一杯都带来更高的长期咽喉与食道癌风险。少喝就意味着更少的乙醛。没有任何分量能像对别人那样被干净地清除掉。",
        "你的 ALDH2 變異清除乙醛（酒精的第一個毒性副產物）的速度很慢，因此它會堆積並滯留。這種堆積正是臉紅、心跳加快和噁心的原因，而乙醛是一級致癌物（IARC）：對喝酒會臉紅的人來說，每一杯都帶來更高的長期咽喉與食道癌風險。少喝就意味著更少的乙醛。沒有任何分量能像對別人那樣被乾淨地清除掉。",
    ),
    "Avoid mixing alcohol with metronidazole or certain other antibiotics. They block this same step and can make even a small drink severe.": (
        "避免将酒精与甲硝唑或某些其他抗生素同用。它们会阻断同一步骤，可能使哪怕一小杯也变得严重。",
        "避免將酒精與甲硝唑或某些其他抗生素同用。它們會阻斷同一步驟，可能使哪怕一小杯也變得嚴重。",
    ),
    # Opioid safety: overdose after a tolerance reset
    # Tolerance-mechanism explainer
    "How tolerance works": ("耐受是如何形成的", "耐受是如何形成的"),
    "Cross-tolerance": ("交叉耐受", "交叉耐受"),
    "Tolerance is shared by receptor, not by name": (
        "耐受按受体共享，而非按名称",
        "耐受按受體共享，而非按名稱",
    ),
    "By mechanism": ("按机制", "按機制"),
    "Recovers in days": ("数天内恢复", "數天內恢復"),
    "Recovers over ~a week": ("约一周内恢复", "約一週內恢復"),
    "Recovers over weeks": ("数周内恢复", "數週內恢復"),
    "Recovers over a month+": ("一个多月内恢复", "一個多月內恢復"),
    "Recovers over months": ("数月内恢复", "數月內恢復"),
    "Fast and real, but recovers fairly quickly once you stop.": (
        "又快又真实，但停用后恢复得相当快。",
        "又快又真實，但停用後恢復得相當快。",
    ),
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
    "A summary of how the drug affects the brain's three main signaling chemicals (serotonin, dopamine, and noradrenaline) and whether it releases them or blocks their reuptake. The slider shows which one it leans toward.": (
        "概述药物如何影响大脑三种主要的信号化学物质（血清素、多巴胺和去甲肾上腺素），以及它是促进释放还是阻断再摄取。滑块显示它更偏向哪一种。",
        "概述藥物如何影響大腦三種主要的訊號化學物質（血清素、多巴胺和正腎上腺素），以及它是促進釋放還是阻斷再攝取。滑桿顯示它更偏向哪一種。",
    ),
    "A busy session": (
        "繁忙的场次",
        "繁忙的場次",
    ),
    "Modeled from pharmacology": ("基于药理学建模", "基於藥理學建模"),
    "How this works": ("运作原理", "運作原理"),
    "What these curves cover": ("这些曲线涵盖什么", "這些曲線涵蓋什麼"),
    "The model is calibrated on five stimulants: amphetamine, methylphenidate, mephedrone, 3-MMC, and 2-MMC. Other substances shape the curves through how they interact with these. Opioids are read through their dopamine activity, mostly to show those interactions.": (
        "该模型基于五种兴奋剂校准：苯丙胺、哌甲酯、4-甲基甲卡西酮、3-MMC 和 2-MMC。其他物质通过与它们的相互作用来影响曲线。阿片类物质则依据其多巴胺活性来解读，主要用于呈现这些相互作用。",
        "此模型基於五種興奮劑校準：安非他命、哌甲酯、4-甲基甲卡西酮、3-MMC 和 2-MMC。其他物質透過與它們的交互作用來影響曲線。鴉片類物質則依據其多巴胺活性來解讀，主要用於呈現這些交互作用。",
    ),
    "This session logs %@, which sit outside the model, so these curves stay empty.": (
        "本场包含 %@，它们不在模型范围内，因此这些曲线为空。",
        "本場包含 %@，它們不在模型範圍內，因此這些曲線為空。",
    ),
    "These curves are built from %@. %@ sit outside the model.": (
        "这些曲线基于 %@ 构建。%@ 不在模型范围内。",
        "這些曲線基於 %@ 構建。%@ 不在模型範圍內。",
    ),
    "Reading the estimate": ("如何理解估算", "如何理解估算"),
    "Compare the shape of a curve more than its exact height.": (
        "多比较曲线的形状，而非其确切高度。",
        "多比較曲線的形狀，而非其確切高度。",
    ),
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
    "Meds due": ("待服用药", "待服用藥"),
    "Med Reminders": ("用药提醒", "用藥提醒"),
    "Opens your meds": ("打开你的用药", "開啟你的用藥"),
    "Times": ("时间", "時間"),
    "Add a Time": ("添加时间", "新增時間"),
    "Add Another Time": ("再添加一个时间", "再新增一個時間"),
    "Anytime": ("随时", "隨時"),
    "anytime": ("随时", "隨時"),
    "no set time": ("未设定时间", "未設定時間"),
    "As needed": ("按需", "按需"),
    "as needed": ("按需", "按需"),
    "no schedule": ("无计划", "無計劃"),
    "up to %lld× daily": ("每日最多 %lld 次", "每日最多 %lld 次"),
    "Up to %lld× daily": ("每日最多 %lld 次", "每日最多 %lld 次"),
    "%lld× daily": ("每日 %lld 次", "每日 %lld 次"),
    "also %@": ("另有 %@", "另有 %@"),
    "before 12:00": ("12:00 之前", "12:00 之前"),
    "12:00 – 17:00": ("12:00 – 17:00", "12:00 – 17:00"),
    "17:00 – 21:00": ("17:00 – 21:00", "17:00 – 21:00"),
    "after 21:00": ("21:00 之后", "21:00 之後"),
    "Quiet": ("静默", "靜默"),
    "quiet": ("静默", "靜默"),
    "Quiet med": ("静默用药", "靜默用藥"),
    "Default": ("默认", "預設"),
    "10 min later": ("10 分钟后", "10 分鐘後"),
    "10 and 30 min later": ("10 分钟和 30 分钟后", "10 分鐘和 30 分鐘後"),
    "Reminders on": ("提醒已开启", "提醒已開啟"),
    "Reminders off": ("提醒已关闭", "提醒已關閉"),
    "Keep track of what you take and when, with gentle reminders set up in one tap. Prescriptions, supplements, vitamins: anything on a schedule.": (
        "记录你服用了什么、何时服用，轻点一下即可设置温和的提醒。处方药、补剂、维生素：任何按计划服用的东西。",
        "記錄你服用了什麼、何時服用，點一下即可設定溫和的提醒。處方藥、補劑、維生素：任何按計劃服用的東西。",
    ),
    "Quiet meds' reminders arrive silently: no buzz, no lock-screen wake. If you use iOS Scheduled Summary, they batch there.": (
        "静默用药的提醒会无声送达：不震动，也不点亮锁定屏幕。如果你使用 iOS 的定时摘要，它们会汇总到那里。",
        "靜默用藥的提醒會無聲送達：不震動，也不亮起鎖定畫面。如果你使用 iOS 的定時摘要，它們會彙整到那裡。",
    ),
    "Ask Again sends another reminder if a dose isn't logged. “Default” uses the intervals in Notification Settings.": (
        "如果一剂还未记录，“再次提醒”会再发一次提醒。“默认”使用通知设置中的间隔。",
        "如果一劑還未記錄，「再次提醒」會再發一次提醒。「預設」使用通知設定中的間隔。",
    ),
    "Asks again a little later if a med still isn't logged, like snooze for an alarm. Adjustable per med.": (
        "如果某项用药仍未被记录，稍后会再问一次，就像闹钟的稍后提醒。可为每项用药单独调整。",
        "如果某項用藥仍未被記錄，稍後會再問一次，就像鬧鐘的稍後提醒。可為每項用藥單獨調整。",
    ),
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
    "Stages this group’s meds": ("将该组用药加入暂存", "將該組用藥加入暫存"),
    "Unstages this group’s meds": ("将该组用药移出暂存", "將該組用藥移出暫存"),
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
    "Staged": ("已暂存", "已暫存"),
    "Your Substances": ("你的物质", "你的物質"),
    # Adherence screen.
    "Add your meds to see adherence": ("添加你的用药以查看依从性", "新增你的用藥以查看依從性"),
    "Adherence tracks how consistently you take your scheduled meds. Add one and this screen starts working.": (
        "依从性追踪你按计划服药的稳定程度。添加一项用药，这个页面就会开始工作。",
        "依從性追蹤你按計劃服藥的穩定程度。新增一項用藥，這個頁面就會開始運作。",
    ),
    "%lld of %lld taken": ("已服用 %lld / %lld", "已服用 %lld / %lld"),
    # Continuous timeline ribbon.
    # "Timeline" itself is already translated above (时间轴).
    "Explore the timeline": ("浏览时间线", "瀏覽時間線"),
    # Substance detail.
    "All phases": ("全部阶段", "全部階段"),
    # PK card: how many distinct studies stand behind one route.
    "%lld studies": ("%lld 项研究", "%lld 項研究"),
    # Intervention ledger — GABA discontinuation evidence (§J).
    "Imipramine": ("丙米嗪", "丙米嗪"),
    "%lld–%lld days": ("%lld–%lld 天", "%lld–%lld 天"),
    "%lld–%lld hours": ("%lld–%lld 小时", "%lld–%lld 小時"),
    "n = %lld": ("n = %lld", "n = %lld"),
    "%lld RCTs": ("%lld项随机对照试验", "%lld項隨機對照試驗"),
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
    "doi:10.3390/ijms27031430": ("doi:10.3390/ijms27031430", "doi:10.3390/ijms27031430"),
    # Gabapentinoid α2δ class (§K.6).
    "Gabapentinoids (α2δ)": (
        "加巴喷丁类（α2δ）",
        "加巴噴丁類（α2δ）",
    ),
    "Gabapentinoids": ("加巴喷丁类", "加巴噴丁類"),
    "Sedative tolerance builds; dependence can develop within weeks of daily use. Phenibut withdrawal is among the most severe.": (
        "镇静耐受性会逐渐建立；每日使用数周即可产生依赖。菲尼布特的戒断反应属于最严重的类型之一。",
        "鎮靜耐受性會逐漸建立；每日使用數週即可產生依賴。菲尼布特的戒斷反應屬於最嚴重的類型之一。",
    ),
    # GABA cognitive impairment safety note (§B).
    # Phenibut protracted-withdrawal warning (§L.2).
    # Detail level (UserProfile).
    "Detail Level": (
        "详细程度",
        "詳細程度",
    ),
    "How much pharmacology is shown by default on substance pages and in the Tolerance tool.": (
        "物质页面和耐受工具默认显示多少药理学内容。",
        "物質頁面和耐受工具預設顯示多少藥理學內容。",
    ),
    "Plain names, pharmacology folded away until you open it.": (
        "使用通俗名称，药理内容默认折叠，需要时再展开。",
        "使用通俗名稱，藥理內容預設折疊，需要時再展開。",
    ),
    "Mechanism and pharmacokinetics open on the page, receptor names in the Tolerance tool.": (
        "机制和药代动力学默认展开，耐受工具使用受体名称。",
        "機制和藥物動力學預設展開，耐受工具使用受體名稱。",
    ),
    # Check-in times (CheckInOfferBanner, CheckInScheduleEditor).
    "Use the suggested times": ("使用建议的时间", "使用建議的時間"),
    "Reset to the suggested times": ("恢复为建议的时间", "恢復為建議的時間"),
    "Adjust these times": ("调整这些时间", "調整這些時間"),
    # Skins store (SkinWardrobe, OnboardingSkinsStep).
    "Black, paper and signal cyan, from the effects index": (
        "黑底、纸白与信号青，来自效应索引",
        "黑底、紙白與訊號青，來自效應索引",
    ),
    "In partnership with substance.wiki ↗": (
        "与 substance.wiki 合作 ↗",
        "與 substance.wiki 合作 ↗",
    ),
    "Skins": ("皮肤", "皮膚"),
    "Make it yours": (
        "让它成为你的样子",
        "讓它成為你的樣子",
    ),
    "Skins pay for Piru's development. The journal, the library, and every tool are free.": (
        "皮肤的收入用于支持 Piru 的开发。日记、物质库和所有工具均免费。",
        "皮膚的收入用於支持 Piru 的開發。日記、物質庫和所有工具均免費。",
    ),
    "Free": (
        "免费",
        "免費",
    ),
    "Paid": (
        "付费",
        "付費",
    ),
    "Wearing This Skin": (
        "正在使用此皮肤",
        "正在使用此皮膚",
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
        "全部皮肤，永久拥有",
        "全部皮膚，永久擁有",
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
    "Piru is on the App Store": (
        "Piru 已上架 App Store",
        "Piru 已在 App Store 上架",
    ),
    "It's the same app with the same journal. Install it from the App Store and it replaces this one, keeping everything you've logged.": (
        "同一个 App，同一本日记。从 App Store 安装后会替换掉这个版本，你记录的一切都会保留。",
        "同一個 App，同一本日記。從 App Store 安裝後會取代這個版本，你記錄的一切都會保留。",
    ),
    "From now on, updates come mainly through the App Store.": (
        "今后的更新主要通过 App Store 发布。",
        "今後的更新主要透過 App Store 發布。",
    ),
    "Open App Store": ("打开 App Store", "開啟 App Store"),
    "Stay on TestFlight": (
        "留在 TestFlight",
        "留在 TestFlight",
    ),
    "Your TestFlight skins stayed behind": (
        "你的 TestFlight 皮肤没有跟过来",
        "你的 TestFlight 皮膚沒有跟過來",
    ),
    "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store, so Piru is back to its own look for now. Get %@ here and it comes back on its own.": (
        "你的日记跟着你过来了。TestFlight 里的皮肤是免费的测试副本，Apple 不会把它们带到 App Store 版，所以 Piru 暂时换回了原本的样子。在这里获取「%@」，它就会自动回来。",
        "你的日記跟著你過來了。TestFlight 裡的皮膚是免費的測試副本，Apple 不會把它們帶到 App Store 版，所以 Piru 暫時換回了原本的樣子。在這裡取得「%@」，它就會自動回來。",
    ),
    "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store. Get %@ here and it's yours for good.": (
        "你的日记跟着你过来了。TestFlight 里的皮肤是免费的测试副本，Apple 不会把它们带到 App Store 版。在这里获取「%@」，它就永久归你。",
        "你的日記跟著你過來了。TestFlight 裡的皮膚是免費的測試副本，Apple 不會把它們帶到 App Store 版。在這裡取得「%@」，它就永久歸你。",
    ),
    "Your journal came with you. Skins from TestFlight were free test copies, and Apple doesn't carry those over to the App Store. Get them here and they're yours for good.": (
        "你的日记跟着你过来了。TestFlight 里的皮肤是免费的测试副本，Apple 不会把它们带到 App Store 版。在这里获取它们，就永久归你。",
        "你的日記跟著你過來了。TestFlight 裡的皮膚是免費的測試副本，Apple 不會把它們帶到 App Store 版。在這裡取得它們，就永久歸你。",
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
    "Paid skins are only in the App Store version now. Skins you buy or redeem there are yours for good.": (
        "付费皮肤现在只在 App Store 版里。在那里购买或兑换的皮肤永久归你。",
        "付費皮膚現在只在 App Store 版裡。在那裡購買或兌換的皮膚永久歸你。",
    ),
    "Skins are on the App Store now": (
        "皮肤现在在 App Store 上",
        "皮膚現在在 App Store 上",
    ),
    "TestFlight builds don't have paid skins anymore, so Piru is back to its own look here. The App Store version has every skin, and your journal comes with you when you switch.": (
        "TestFlight 版本不再提供付费皮肤，所以 Piru 在这里换回了原本的样子。App Store 版有全部皮肤，换过去时你的日记会一起带过去。",
        "TestFlight 版本不再提供付費皮膚，所以 Piru 在這裡換回了原本的樣子。App Store 版有全部皮膚，換過去時你的日記會一起帶過去。",
    ),
    "TestFlight builds don't have paid skins anymore. The App Store version has every skin, and your journal comes with you when you switch.": (
        "TestFlight 版本不再提供付费皮肤。App Store 版有全部皮肤，换过去时你的日记会一起带过去。",
        "TestFlight 版本不再提供付費皮膚。App Store 版有全部皮膚，換過去時你的日記會一起帶過去。",
    ),
    "Redeem a Code": (
        "兑换代码",
        "兌換代碼",
    ),
    # What CYP2D6 does to a substance (CYP2D6NoteSection).
    "Activated by CYP2D6": ("由 CYP2D6 活化", "由 CYP2D6 活化"),
    "Cleared by CYP2D6": ("由 CYP2D6 清除", "由 CYP2D6 清除"),
    "CYP2D6 converts %@ into an active metabolite.": (
        "CYP2D6 将 %@ 转化为一种活性代谢物。",
        "CYP2D6 將 %@ 轉化為一種活性代謝物。",
    ),
    "CYP2D6 is the main enzyme clearing %@ from the body.": (
        "CYP2D6 是将 %@ 从体内清除的主要酶。",
        "CYP2D6 是將 %@ 從體內清除的主要酶。",
    ),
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
    "Close-up": ("近", "近"),
    "Zoom": ("缩放", "縮放"),
    # import file errors
    "The file is empty. Nothing was saved into it, so export again and wait for the save to finish before importing.": (
        "文件是空的。没有任何内容保存进去，请重新导出，等保存完成后再导入。",
        "檔案是空的。沒有任何內容儲存進去，請重新匯出，等儲存完成後再匯入。",
    ),
    "This file isn't a Piru export or a PsychonautWiki journal.": (
        "此文件不是 Piru 导出文件，也不是 PsychonautWiki 日记。",
        "此檔案不是 Piru 匯出檔案，也不是 PsychonautWiki 日記。",
    ),
    "This is an encrypted Piru backup. Import it from Tools → Data & Backup, which asks for its passphrase.": (
        "这是加密的 Piru 备份。请在“工具 → 数据与备份”中导入，届时会要求输入其密码短语。",
        "這是加密的 Piru 備份。請在「工具 → 資料與備份」中匯入，屆時會要求輸入其密碼短語。",
    ),
    "Import…": ("导入…", "匯入…"),
    "Already keep a journal? Import a Piru backup, encrypted or not, or a PsyLog or DrugsPRO export. Or start with a clean slate.": (
        "已经在记录了？导入 Piru 备份（加密或未加密均可）、PsyLog 或 DrugsPRO 的导出文件。或者从头开始。",
        "已經在記錄了？匯入 Piru 備份（加密或未加密皆可）、PsyLog 或 DrugsPRO 的匯出檔案。或者從頭開始。",
    ),
    "This backup is encrypted. Enter the passphrase it was made with.": (
        "此备份已加密。请输入创建它时使用的口令。",
        "此備份已加密。請輸入建立它時使用的通行碼。",
    ),
    "Unlock": (
        "解锁",
        "解鎖",
    ),
    "Encrypted backup": (
        "加密备份",
        "加密備份",
    ),
    "Pick the .piruenc file and enter its passphrase.": (
        "选择 .piruenc 文件并输入其密码短语。",
        "選擇 .piruenc 檔案並輸入其密碼短語。",
    ),
    "Stock that counts itself": (
        "会自己计数的库存",
        "會自己計數的庫存",
    ),
    "Add what you have on hand, or scan the box. Every dose you log comes off it, with days left and a heads-up before you run out.": (
        "添加你手头的存量，或扫描药盒。每记录一次剂量都会自动扣除，并显示剩余天数，在用完之前提醒你。",
        "新增你手邊的存量，或掃描藥盒。每記錄一次劑量都會自動扣除，並顯示剩餘天數，在用完之前提醒你。",
    ),
    "Dose logged · 1 tab taken off": (
        "已记录剂量 · 扣除 1 片",
        "已記錄劑量 · 扣除 1 錠",
    ),
    "%lld tabs · about %lld days left": (
        "%lld 片 · 约剩 %lld 天",
        "%lld 錠 · 約剩 %lld 天",
    ),
    "A Piru, PsychonautWiki, or DrugsPRO file, or an encrypted backup": (
        "Piru、PsychonautWiki 或 DrugsPRO 文件，或加密备份",
        "Piru、PsychonautWiki 或 DrugsPRO 檔案，或加密備份",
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
    "Counted in %@. A dose logged in mg is taken off at this strength.": (
        "以 %@ 计数。以 mg 记录的剂量会按此规格扣除。",
        "以 %@ 計數。以 mg 記錄的劑量會按此規格扣除。",
    ),
    "Due at %@": (
        "%@ 应服",
        "%@ 應服",
    ),
    "Your Body": (
        "你的身体",
        "你的身體",
    ),
    "Splits a busy session's overlapping curves into one lane per substance.": (
        "将繁忙场次中重叠的曲线按物质拆分为各自的泳道。",
        "將繁忙場次中重疊的曲線按物質拆分為各自的泳道。",
    ),
    "How many substances a session needs before it splits into lanes.": (
        "一个场次需要多少种物质才会拆分为泳道。",
        "一個場次需要多少種物質才會拆分為泳道。",
    ),
    "Adds a per-dose grapefruit toggle for substances whose breakdown grapefruit slows (CYP3A4), so the entry records it.": (
        "为西柚会减缓其分解（CYP3A4）的物质添加逐剂西柚开关，让记录保留这一信息。",
        "為葡萄柚會減緩其分解（CYP3A4）的物質加入逐劑葡萄柚開關，讓記錄保留這一資訊。",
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
    "%@ modeled active until ~%@": ("%@ 模型估计活跃至约 %@", "%@ 模型估計活躍至約 %@"),
    "with %@ %@ · %@ ago": ("与 %@ %@ 同用 · %@前", "與 %@ %@ 同用 · %@前"),
    "with %@ · %@ ago": ("与 %@ 同用 · %@前", "與 %@ 同用 · %@前"),
    "%@ → %@": ("%@ → %@", "%@ → %@"),
    "%@, source: %@": ("%@，来源：%@", "%@，來源：%@"),
    "%@h": ("%@ 小时", "%@ 小時"),
    "%@h ago": ("%@ 小时前", "%@ 小時前"),
    "%@–%@ days": ("%@–%@ 天", "%@–%@ 天"),
    "%@–%@ months": ("%@–%@ 个月", "%@–%@ 個月"),
    "%@–%@ weeks": ("%@–%@ 周", "%@–%@ 週"),
    "%lld days logged": ("已记录 %lld 天", "已記錄 %lld 天"),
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
    "A reminder to drink some water.": ("提醒你喝点水。", "提醒你喝點水。"),
    "A reminder to drink some water. Stimulants can mask thirst.": (
        "提醒你喝点水。兴奋剂可能掩盖口渴。",
        "提醒你喝點水。興奮劑可能掩蓋口渴。",
    ),
    "A reminder to have some water if you can.": (
        "提醒你方便的话喝点水。",
        "提醒你方便的話喝點水。",
    ),
    "A reminder to sip, and to favor electrolytes. With this class more water is not safer.": (
        "提醒你小口喝，并优先选含电解质的饮品。对这一类来说，水喝得更多并不更安全。",
        "提醒你小口喝，並優先選含電解質的飲品。對這一類來說，水喝得更多並不更安全。",
    ),
    "A warm bath can ease the achy, restless feeling, with someone in earshot.": (
        "泡个热水澡能缓解酸痛和坐立不安，让人待在听得见你的地方。",
        "泡個熱水澡能緩解痠痛和坐立不安，讓人待在聽得見你的地方。",
    ),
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
    "An export or backup is made when you ask and saved where you choose.": (
        "只有在你要求时才会生成导出或备份，并保存到你选择的位置。",
        "只有在你要求時才會生成匯出或備份，並儲存到你選擇的位置。",
    ),
    "An injected ester releases slowly from the oil depot, splits into the free hormone, and clears. This curve sums your logged esters into an illustrative serum estimate, not a lab result.": (
        "注射的酯从油性储库中缓慢释放，分解为游离激素，然后被清除。这条曲线把你记录的各种酯汇总为一个示意性的血清估计值，而非化验结果。",
        "注射的酯從油性儲庫中緩慢釋放，分解為游離荷爾蒙，然後被清除。這條曲線把你記錄的各種酯彙總為一個示意性的血清估計值，而非檢驗結果。",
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
    "Avoid screens and doom-scrolling while you're this impressionable.": (
        "在你还这么容易受影响的时候，避开屏幕和无休止的负面刷屏。",
        "在你還這麼容易受影響的時候，避開螢幕和無休止的負面刷屏。",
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
    "Check how substances interact": ("查看物质间的相互作用", "查看物質間的相互作用"),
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
    "Commonly reported here. Some people find moving a little easier than sitting still.": (
        "这里很常见。有些人觉得稍微动一动比坐着不动更好受。",
        "這裡很常見。有些人覺得稍微動一動比坐著不動更好受。",
    ),
    "Commonly reported on the way down. Note when it started.": (
        "下行阶段常见。记下它是什么时候开始的。",
        "下行階段常見。記下它是什麼時候開始的。",
    ),
    "Commonly reported while a stimulating dose is active. The curve is an estimate and can't say when you will sleep.": (
        "在有兴奋作用的剂量仍然活跃期间很常见。曲线只是估计，无法说明你什么时候能睡着。",
        "在有興奮作用的劑量仍然活躍期間很常見。曲線只是估計，無法說明你什麼時候能睡著。",
    ),
    "Commonly reported with this class. A familiar person or place helps more than arguing with the thought.": (
        "这一类常见的报告。熟悉的人或地方，比和这个念头争辩更有用。",
        "這一類常見的報告。熟悉的人或地方，比和這個念頭爭辯更有用。",
    ),
    "Commonly reported with this class. Something small now still counts.": (
        "这一类常见的报告。现在吃一点小东西也算数。",
        "這一類常見的報告。現在吃一點小東西也算數。",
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
    "Copies only when you ask": ("只在你要求时才生成副本", "只在你要求時才生成副本"),
    "Couldn't access the secure keychain.": ("无法访问安全钥匙串。", "無法存取安全鑰匙圈。"),
    "Couldn't decrypt this backup. The passphrase may be wrong, or the file may be damaged.": (
        "无法解密此备份。口令可能有误，或文件已损坏。",
        "無法解密此備份。通行碼可能有誤，或檔案已損毀。",
    ),
    "Couldn't derive a key from the passphrase.": (
        "无法从口令派生密钥。",
        "無法從通行碼衍生金鑰。",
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
    "Display name": ("显示名称", "顯示名稱"),
    "Distress or perceptual changes that persist for days are worth taking to a professional.": (
        "持续数天的痛苦或知觉变化，值得去找专业人士看看。",
        "持續數天的痛苦或知覺變化，值得去找專業人士看看。",
    ),
    "Do not drive or operate machinery. Feeling normal does not establish that you can drive safely.": (
        "不要开车或操作机械。感觉正常并不能证明你可以安全驾驶。",
        "不要開車或操作機械。感覺正常並不能證明你可以安全駕駛。",
    ),
    "Do not drive. Feeling less sedated does not establish that memory or coordination are unimpaired.": (
        "不要开车。感觉没那么困，并不能证明记忆或协调性没有受损。",
        "不要開車。感覺沒那麼睏，並不能證明記憶或協調性沒有受損。",
    ),
    "Do not drive. Feeling normal does not establish that you can drive safely.": (
        "不要开车。感觉正常并不能证明你可以安全驾驶。",
        "不要開車。感覺正常並不能證明你可以安全駕駛。",
    ),
    "Do not drive. Impairment outlasts the feeling of being high.": (
        "不要开车。功能受损持续的时间比“嗨”的感觉更长。",
        "不要開車。功能受損持續的時間比「嗨」的感覺更長。",
    ),
    "Dose Ranges": ("剂量范围", "劑量範圍"),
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
    "Eat something, even without hunger. Protein and complex carbs are the usual suggestion.": (
        "即使不饿也吃点东西。通常建议蛋白质和复合碳水。",
        "即使不餓也吃點東西。通常建議蛋白質和複合碳水。",
    ),
    "Edibles also come on slowly, usually 30 minutes to 2 hours, and last much longer, often 6–10 hours. That slow start is the redose trap: more taken before the first dose has arrived stacks into a far stronger, longer experience than intended.": (
        "食用型起效也慢，通常要 30 分钟到 2 小时，而且持续得久得多，常常 6–10 小时。这种慢起效正是补服的陷阱：在第一剂还没上来之前再吃，叠起来的体验会比预想的强得多、久得多。",
        "食用型起效也慢，通常要 30 分鐘到 2 小時，而且持續得久得多，常常 6–10 小時。這種慢起效正是補服的陷阱：在第一劑還沒上來之前再吃，疊起來的體驗會比預想的強得多、久得多。",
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
    "Estimated onset ~%@ · easing off ~%@": (
        "估计起效约 %@ · 约 %@ 开始减弱",
        "估計起效約 %@ · 約 %@ 開始減弱",
    ),
    "Estimated peak window from reference data. How are you feeling?": (
        "根据参考数据估计的峰值时段。你现在感觉怎么样？",
        "根據參考資料估計的峰值時段。你現在感覺怎麼樣？",
    ),
    "Estimates only. Verify against your product and a clinician.": (
        "仅为估算。请对照你的产品，并向临床医生核实。",
        "僅為估算。請對照你的產品，並向臨床醫師核實。",
    ),
    "European Union Drugs Agency": ("欧盟毒品管理局", "歐盟毒品管理局"),
    "Every source recorded in the substance database that ships with Piru.": (
        "Piru 随附的物质数据库中记录的每一个来源。",
        "Piru 隨附的物質資料庫中記錄的每一個來源。",
    ),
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
    "From your last 48 hours": ("来自你最近 48 小时", "來自你最近 48 小時"),
    "Gentle massage eases a sore jaw.": ("轻轻按摩能缓解下颌酸痛。", "輕輕按摩能緩解下頜痠痛。"),
    "Group by": ("分组方式", "分組方式"),
    "Half-Life Calculator": ("半衰期计算器", "半衰期計算器"),
    "Half-life": ("半衰期", "半衰期"),
    "h": ("小时", "小時"),
    "modeled at %@": ("按 %@ 建模", "按 %@ 建模"),
    "Handling & storage": ("处理与储存", "處理與儲存"),
    "Have feedback, questions, or want to discuss the app? Join our Discord.": (
        "有反馈、疑问，或想讨论这款应用？加入我们的 Discord。",
        "有回饋、疑問，或想討論這款應用程式？加入我們的 Discord。",
    ),
    "Headaches and fatigue are common.": ("头痛和疲劳很常见。", "頭痛和疲勞很常見。"),
    "Help": ("帮助", "說明"),
    "How Encryption Works": ("加密原理", "加密原理"),
    "How long that lasts varies between people, and the kinetics in humans aren't well measured.": (
        "持续多久因人而异，人体中的动力学也没有被很好地测量过。",
        "持續多久因人而異，人體中的動力學也沒有被很好地測量過。",
    ),
    "How strong that is tracks how much and how often you've been using.": (
        "其强度取决于你用了多少、多频繁。",
        "其強度取決於你用了多少、多頻繁。",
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
    "In your system": ("体内残留", "體內殘留"),
    "InChIKey": ("InChIKey", "InChIKey"),
    "It estimates a level. It never suggests a dose or a target. Your lab results fit the model to your measurements, which doesn't establish accuracy between them.": (
        "它估计一个水平，从不建议剂量或目标。你的化验结果让模型贴合你的测量值，但这并不能证明各次测量之间的准确性。",
        "它估計一個水平，從不建議劑量或目標。你的化驗結果讓模型貼合你的測量值，但這並不能證明各次測量之間的準確性。",
    ),
    "It estimates a level. It never suggests a dose or a target. Your lab results fit the model to your measurements, which doesn't establish accuracy between them. The reference lines are your own.": (
        "它估计一个水平，从不建议剂量或目标。你的化验结果让模型贴合你的测量值，但这并不能证明各次测量之间的准确性。参考线是你自己的。",
        "它估計一個水平，從不建議劑量或目標。你的化驗結果讓模型貼合你的測量值，但這並不能證明各次測量之間的準確性。參考線是你自己的。",
    ),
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
    "Levels vary a lot between people, so an uncalibrated curve is a starting point, not a reading. One blood test fits the height. Two on different days fit the shape too. Retest after any change in dose, ester, interval, or site.": (
        "不同人之间水平差异很大，所以未校准的曲线是一个起点，不是一次读数。一次血检拟合高度，不同日子的两次还能拟合形状。剂量、酯、间隔或注射部位有任何变化后都要重新检测。",
        "不同人之間水平差異很大，所以未校準的曲線是一個起點，不是一次讀數。一次血檢擬合高度，不同日子的兩次還能擬合形狀。劑量、酯、間隔或注射部位有任何變化後都要重新檢測。",
    ),
    "License": ("许可", "許可"),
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
    "Log a few doses and the modeled tolerance shows up here. The model sees only what is logged, so an empty screen says nothing about your actual tolerance.": (
        "记录几次剂量，模型估计的耐受就会显示在这里。模型只看得到已记录的内容，所以空白的页面并不说明你实际的耐受情况。",
        "記錄幾次劑量，模型估計的耐受就會顯示在這裡。模型只看得到已記錄的內容，所以空白的頁面並不說明你實際的耐受情況。",
    ),
    "Log medications and substances, record how you feel, and explore referenced information. Piru is a record and a reference, not medical advice.": (
        "记录药物和物质，记下你的感受，并查阅有出处的信息。Piru 是一份记录和参考资料，不是医疗建议。",
        "記錄藥物和物質，記下你的感受，並查閱有出處的資訊。Piru 是一份記錄和參考資料，不是醫療建議。",
    ),
    "Look up interactions, explore a tolerance model, track your stock, and work out a solution's concentration.": (
        "查询相互作用、探索耐受模型、追踪库存，并计算溶液的浓度。",
        "查詢相互作用、探索耐受模型、追蹤庫存，並計算溶液的濃度。",
    ),
    "Low mood after a stimulant is commonly reported. If it turns into thoughts of harming yourself, use the numbers in Get Help.": (
        "兴奋剂之后常有人情绪低落。如果它变成了伤害自己的念头，请使用“获取帮助”里的号码。",
        "興奮劑之後常有人情緒低落。如果它變成了傷害自己的念頭，請使用「取得協助」裡的號碼。",
    ),
    "Low mood, fatigue and emotional sensitivity in the days after are commonly reported.": (
        "之后几天常有人情绪低落、疲劳、情绪敏感。",
        "之後幾天常有人情緒低落、疲勞、情緒敏感。",
    ),
    "Lower Ki means tighter binding. Affinity below ~100 nM is usually considered high.": (
        "Ki 越低表示结合越紧密。亲和力低于约 100 nM 通常被视为较高。",
        "Ki 越低表示結合越緊密。親和力低於約 100 nM 通常被視為較高。",
    ),
    "Lyophilized powder (vial)": ("冻干粉（药瓶）", "凍乾粉（藥瓶）"),
    "Make an encrypted backup whenever you're ready, from Tools.": (
        "准备好时，随时可以在“工具”中制作加密备份。",
        "準備好時，隨時可以在「工具」中製作加密備份。",
    ),
    "Mechanism": ("作用机制", "作用機制"),
    "Memory and coordination can stay impaired after the sedation lifts.": (
        "镇静感消退后，记忆和协调性仍可能受损。",
        "鎮靜感消退後，記憶和協調性仍可能受損。",
    ),
    "Merge With Current Data": ("与当前数据合并", "與目前資料合併"),
    "Merge keeps your current entries and adds the backup's. Replace deletes your current data first (a recovery snapshot is taken automatically) and restores only the backup.": (
        "合并会保留你当前的记录并加入备份中的记录。替换会先删除你当前的数据（系统会自动创建可恢复的快照），然后仅恢复备份内容。",
        "合併會保留你目前的記錄並加入備份中的記錄。取代會先刪除你目前的資料（系統會自動建立可還原的快照），然後僅還原備份內容。",
    ),
    "Model near zero": ("模型接近零", "模型接近零"),
    "Model reaches zero": ("模型归零", "模型歸零"),
    "Modeled as active": (
        "模型估计仍在起效",
        "模型估計仍在起效",
    ),
    "Modeled effects end ~%@": ("模型估计效果结束于约 %@", "模型估計效果結束於約 %@"),
    "Modeled effects end ~%@, after most bedtimes.": (
        "模型估计效果结束于约 %@，晚于大多数人的就寝时间。",
        "模型估計效果結束於約 %@，晚於大多數人的就寢時間。",
    ),
    "Modeled level over time": ("模型估计水平随时间变化", "模型估計水平隨時間變化"),
    "Modeled Levels": ("模型估计水平", "模型估計水平"),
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
    "Most entries: %@": ("条目最多：%@", "條目最多：%@"),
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
    "Opioid MME": (
        "阿片类 MME",
        "鴉片類 MME",
    ),
    "Opioids release histamine, and itching is commonly reported. Piru can't tell that from an allergy. Swelling of the mouth or throat, or trouble breathing, is an emergency.": (
        "阿片类会释放组胺，常有人感到瘙痒。Piru 无法把它与过敏区分开。口腔或喉咙肿胀，或呼吸困难，属于急症。",
        "鴉片類會釋放組織胺，常有人感到瘙癢。Piru 無法把它與過敏區分開。口腔或喉嚨腫脹，或呼吸困難，屬於急症。",
    ),
    "Optional dose tiers, in your chosen unit. Leave blank to keep the library values.": (
        "可选剂量分级，使用你选择的单位。留空则保留库中数值。",
        "可選劑量分級，使用你選擇的單位。留空則保留資料庫數值。",
    ),
    "Optional. Feeds the active-substance and clearance estimates.": (
        "可选。用于活性物质与清除估算。",
        "可選。用於活性物質與清除估算。",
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
    "Pharma Search": ("药理搜索", "藥理搜尋"),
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
    "Piru can't assess how you are. The people at the numbers below can.": (
        "Piru 无法评估你的状况。下面这些号码另一端的人可以。",
        "Piru 無法評估你的狀況。下面這些號碼另一端的人可以。",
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
    "Reconstitution calculator": ("复溶计算器", "復溶計算器"),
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
    "Rest when your body asks for it": ("身体想休息时就休息", "身體想休息時就休息"),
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
    "Restore Latest iCloud Backup": ("恢复最新的 iCloud 备份", "還原最新的 iCloud 備份"),
    "Results (%lld)": (
        "结果（%lld）",
        "結果（%lld）",
    ),
    "Room temperature": ("室温", "室溫"),
    "Route not yet migrated:": ("路径尚未迁移：", "途徑尚未遷移："),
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
    "See the model's estimate of what is still active": (
        "查看模型对仍在活跃的内容的估计",
        "檢視模型對仍在活躍的內容的估計",
    ),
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
    "Showing the guide for the classes you logged in the last 48 hours. Tap above for the full guide.": (
        "正在显示你最近 48 小时内所记录类别的指南。点按上方查看完整指南。",
        "正在顯示你最近 48 小時內所記錄類別的指南。點按上方檢視完整指南。",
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
    "Sleep quality may be off tonight.": (
        "今晚的睡眠质量可能不佳。",
        "今晚的睡眠品質可能不佳。",
    ),
    "Slow-release implant": ("缓释植入剂", "緩釋植入劑"),
    "Small sips once it settles. Vomiting while very drowsy is an emergency. Stay on your side and get help.": (
        "等它平息后小口喝水。在非常昏沉时呕吐属于急症。保持侧卧并寻求帮助。",
        "等它平息後小口喝水。在非常昏沉時嘔吐屬於急症。保持側臥並尋求協助。",
    ),
    "Solution Math": ("溶液计算", "溶液計算"),
    "Solutions": ("溶液", "溶液"),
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
    "Substance contains…": ("物质包含…", "物質包含…"),
    "Supplied as": ("供应形式", "供應形式"),
    "TCAs typically blunt MDMA rather than potentiating it, which can prompt redosing; the main risk is added strain on heart rate and blood pressure.": (
        "TCA 通常会削弱而不是增强 MDMA，这会让人服用更多；更大的问题是对心率和血压的额外负担。",
        "TCA 通常會削弱而不是增強 MDMA，這會讓人服用更多；更大的問題是對心率和血壓的額外負擔。",
    ),
    "Taking more in reaction to the rebound reinforces the cycle.": (
        "因为反跳就再服，会强化这个循环。",
        "因為反跳就再服，會強化這個循環。",
    ),
    "Taking more to put off the crash delays it.": (
        "为了推迟下头而补服，会延后下头的时间。",
        "為了推遲下頭而補服，會延後下頭的時間。",
    ),
    "Taking more to put off the low mood delays it.": (
        "为了推迟情绪低落而补服，会延后它出现的时间。",
        "為了推遲情緒低落而補服，會延後它出現的時間。",
    ),
    "Taking more within the same session adds to what is still active.": (
        "在同一场次中再服，会叠加到仍在起效的部分上。",
        "在同一場次中再服，會疊加到仍在起效的部分上。",
    ),
    "Target dose": ("目标剂量", "目標劑量"),
    "Text detected from the label. Check the name, strength and formulation before saving. A scan can't verify what is inside the box. Not medical advice.": (
        "从标签上识别出的文字。保存前请核对名称、规格和剂型。扫描无法验证盒子里面装的是什么。非医疗建议。",
        "從標籤上識別出的文字。儲存前請核對名稱、規格和劑型。掃描無法驗證盒子裡面裝的是什麼。非醫療建議。",
    ),
    "That total is in the heavy range of the sources. Overheating, confusion or rigid muscles need emergency help.": (
        "这个总量已处于各来源所列的大剂量范围。过热、意识混乱或肌肉僵直需要紧急救助。",
        "這個總量已處於各來源所列的大劑量範圍。過熱、意識混亂或肌肉僵直需要緊急救助。",
    ),
    "The Endocrine Society / WPATH SOC8 monitoring range for adults on masculinizing testosterone, drawn as reference lines. The range from your clinician or laboratory report takes precedence.": (
        "内分泌学会 / WPATH SOC8 针对接受男性化睾酮治疗的成人的监测范围，绘制为参考线。以你的临床医生或化验报告给出的范围为准。",
        "內分泌學會 / WPATH SOC8 針對接受男性化睪固酮治療的成人的監測範圍，繪製為參考線。以你的臨床醫生或化驗報告給出的範圍為準。",
    ),
    "The fog is reported to clear over hours. If it doesn't, seek medical help.": (
        "有人报告这种迷糊感会在数小时内消退。如果没有消退，请就医。",
        "有人報告這種迷糊感會在數小時內消退。如果沒有消退，請就醫。",
    ),
    "The groups within it": ("其中的分类", "其中的分類"),
    "The model puts ≈%@ %@ of your %@ %@ dose (%@) as still active, ~%lld%%": (
        "模型估计你 %3$@ %4$@ 的剂量（%5$@）中约有 ≈%1$@ %2$@ 仍在活跃，约 %6$lld%%",
        "模型估計你 %3$@ %4$@ 的劑量（%5$@）中約有 ≈%1$@ %2$@ 仍在活躍，約 %6$lld%%",
    ),
    "Large reviews do not support the traditional contraindication for this pairing. Both agents still strain the heart.": (
        "过去那条“绝不可混用”的警告依据很少：大型综述并未发现它所预言的危害。两者仍然都会给心脏增加负担。",
        "過去那條「絕不可混用」的警告依據很少：大型綜述並未發現它所預言的危害。兩者仍然都會給心臟增加負擔。",
    ),
    "The protocol below reflects community or investigational use, not validated human dosing or medical advice. Many of these compounds are WADA-prohibited and lack human safety data.": (
        "下方方案反映社区或试验性用途，并非经过验证的人体剂量或医疗建议。其中许多化合物被 WADA 禁用，且缺乏人体安全数据。",
        "下方方案反映社群或試驗性用途，並非經過驗證的人體劑量或醫療建議。其中許多化合物被 WADA 禁用，且缺乏人體安全資料。",
    ),
    "Things feeling 'weird' for a while is commonly reported.": (
        "常有人会有一段时间觉得“怪怪的”。",
        "常有人會有一段時間覺得「怪怪的」。",
    ),
    "This backup uses a newer format (v%lld) than this version of Piru understands. Please update the app.": (
        "此备份使用的格式（v%lld）比当前 Piru 版本更新。请更新应用。",
        "此備份使用的格式（v%lld）比目前 Piru 版本更新。請更新 App。",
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
    "This device's backup key isn't available yet. If you just signed in, give iCloud Keychain a moment to sync.": (
        "此设备的备份密钥尚不可用。如果你刚刚登录，请稍候让 iCloud 钥匙串完成同步。",
        "此裝置的備份金鑰尚無法使用。若你剛登入，請稍候讓 iCloud 鑰匙圈完成同步。",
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
    "Tools for the details": ("处理细节的工具", "處理細節的工具"),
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
    "What sources report about the hours after each class wears off. It describes the class, never your condition.": (
        "各来源对每一类消退后数小时的报告。它描述的是这一类，从不描述你的状况。",
        "各來源對每一類消退後數小時的報告。它描述的是這一類，從不描述你的狀況。",
    ),
    "What the model estimates is still active": (
        "模型估计仍在活跃的内容",
        "模型估計仍在活躍的內容",
    ),
    "Work out a solution's concentration, or the solvent a target concentration needs.": (
        "计算溶液的浓度，或达到目标浓度所需的溶剂量。",
        "計算溶液的濃度，或達到目標濃度所需的溶劑量。",
    ),
    "You don't have to do this alone": ("你不必独自面对", "你不必獨自面對"),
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
    "Your own read of how affected you are is unreliable while dissociated.": (
        "处于解离状态时，你对自己受影响程度的判断并不可靠。",
        "處於解離狀態時，你對自己受影響程度的判斷並不可靠。",
    ),
    "Your recorded amounts, timing, and self-reported effects, at a glance.": (
        "你记录的用量、时间和自我报告的效果，一目了然。",
        "你記錄的用量、時間和自我報告的效果，一目瞭然。",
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
    "%lld mechanisms plotted from their modeled level now.": (
        "%lld 条机制，按各自当前的模型推算水平绘制。",
        "%lld 條機制，按各自目前的模型推算水平繪製。",
    ),
    "%lld percent, modeled": ("百分之 %lld，模型推算", "百分之 %lld，模型推算"),
    "A fast within-session fade, plus a modest, slower shift with heavy use. The effect on the heart fades far less than the felt effect.": (
        "场次内的快速衰减，加上重度使用时幅度不大、更慢的变化。对心脏的作用衰减远小于主观感受到的作用。",
        "場次內的快速衰減，加上重度使用時幅度不大、更慢的變化。對心臟的作用衰減遠小於主觀感受到的作用。",
    ),
    "A heads-up when your 12-hour total of one substance reaches the heavy range listed in its sources.": (
        "当某一物质 12 小时内的累计量达到其来源列出的大剂量区间时提醒你。",
        "當某一物質 12 小時內的累計量達到其來源列出的大劑量區間時提醒你。",
    ),
    "A modeled relative load from your logged doses. It models receptor drive, not how you feel.": (
        "根据你记录的剂量推算出的相对负荷。它推算的是受体驱动，不是你的感受。",
        "根據你記錄的劑量推算出的相對負荷。它推算的是受體驅動，不是你的感受。",
    ),
    "A record and a model, not medical advice. Exposure uses published equivalents where they exist, and the substance's typical dose otherwise.": (
        "这是一份记录和一个模型，不是医疗建议。暴露量在有已发表等效换算时采用该换算，否则采用该物质的典型剂量。",
        "這是一份紀錄和一個模型，不是醫療建議。暴露量在有已發表等效換算時採用該換算，否則採用該物質的典型劑量。",
    ),
    "A reminder at each time you set for a med. Tapping it opens Quick Log with that time's meds staged.": (
        "在你为药物设定的每个时间提醒你。点按提醒会打开快捷记录，并预先载入该时间的药物。",
        "在你為藥物設定的每個時間提醒你。點按提醒會開啟快捷記錄，並預先載入該時間的藥物。",
    ),
    "A second dose soon after the first has a weaker effect because the fast-releasing pool has been reduced (tachyphylaxis). It refills overnight, so this differs from the slower tolerance below.": (
        "第一剂后不久补服，效果会更弱，因为快速释放的储备已减少（快速耐受）。这部分储备会在一夜间补充，因此与下方变化较慢的耐受不同。",
        "第一劑後不久補服，效果會更弱，因為快速釋放的儲備已減少（快速耐受）。這部分儲備會在一夜間補充，因此與下方變化較慢的耐受不同。",
    ),
    "A wind-down reminder late into long stimulant sessions.": (
        "在长时间兴奋剂场次的后段提醒你收尾。",
        "在長時間興奮劑場次的後段提醒你收尾。",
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
    "All substance data ships with the app. Reorder sources to choose which one wins when they disagree on a fact.": (
        "所有物质数据都随应用一起附带。调整来源顺序，即可决定它们对同一事实有分歧时以哪一个为准。",
        "所有物質資料都隨 App 一起附帶。調整來源順序，即可決定它們對同一事實有分歧時以哪一個為準。",
    ),
    "Barely builds tolerance; stopping suddenly can make blood pressure rebound hard.": (
        "几乎不产生耐受；突然停用可能让血压强烈反弹。",
        "幾乎不產生耐受；突然停用可能讓血壓強烈反彈。",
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
    "Change what Piru can see anytime in the Health app's settings.": (
        "你随时可以在“健康”App 的设置中更改 Piru 能看到的内容。",
        "你隨時可以在「健康」App 的設定中更改 Piru 能看到的內容。",
    ),
    "Chinese-language community wiki.": ("中文社区维基。", "中文社群維基。"),
    "Commonly reported with this class. A severe tremor, or one that comes with confusion or a high temperature, is a reason to get help now.": (
        "该类药物常有这种报告。严重的震颤，或伴随意识混乱、高热的震颤，应当立刻求助。",
        "該類藥物常有這種回報。嚴重的顫抖，或伴隨意識混亂、高燒的顫抖，應當立刻求助。",
    ),
    "Community database.": ("社区数据库。", "社群資料庫。"),
    "Community database. TripSit's combination data is a quick overview; research each combination further.": (
        "社区数据库。TripSit 的组合数据只是快速概览；请对每一种组合再作查证。",
        "社群資料庫。TripSit 的組合資料只是快速概覽；請對每一種組合再作查證。",
    ),
    "Community encyclopedia.": ("社区百科。", "社群百科。"),
    "Connect Apple Health to show your heart rate on the graph beside your entries.": (
        "连接 Apple Health，即可在条目旁的图表上显示你的心率。",
        "連接 Apple Health，即可在項目旁的圖表上顯示你的心率。",
    ),
    "Content outside those licenses (quotations from published books, manufacturers' label text, and figures from reference tables) belongs to its owners, and is shown for reference under their terms. Piru makes no claim to the correctness of any source.": (
        "这些许可之外的内容（引自出版书籍的段落、生产商的说明书文本、参考表格中的数值）归其所有者所有，并按其条款在此供参考。Piru 不对任何来源的正确性作任何主张。",
        "這些授權之外的內容（引自出版書籍的段落、製造商的藥品仿單文字、參考表格中的數值）歸其所有者所有，並依其條款在此供參考。Piru 不對任何來源的正確性作任何主張。",
    ),
    "Created when you ask and saved where you choose. Exports are unencrypted unless you choose an encrypted backup.": (
        "由你发起创建，保存到你选择的位置。除非你选择加密备份，否则导出的文件不加密。",
        "由你發起建立，儲存到你選擇的位置。除非你選擇加密備份，否則匯出的檔案不加密。",
    ),
    "Data from dose.wiki, Wikidata and openFDA.": (
        "数据来自 dose.wiki、Wikidata 和 openFDA。",
        "資料來自 dose.wiki、Wikidata 和 openFDA。",
    ),
    "Data from published literature, product labels, and community databases, provided as is and without warranty. Not medical advice.": (
        "数据来自已发表文献、产品说明书和社区数据库，按原样提供，不附带任何保证。不是医疗建议。",
        "資料來自已發表文獻、藥品仿單和社群資料庫，依原樣提供，不附帶任何保證。不是醫療建議。",
    ),
    "Details are in Settings under About Piru.": (
        "详情见“设置”中的“关于 Piru”。",
        "詳情見「設定」中的「關於 Piru」。",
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
    "Everything Piru stores in the app on this device. Device and iCloud backups made by your settings include it.": (
        "Piru 在本设备的应用内存储的全部内容。按你的设置所做的设备备份和 iCloud 备份也会包含它。",
        "Piru 在本裝置的 App 內儲存的全部內容。按你的設定所做的裝置備份和 iCloud 備份也會包含它。",
    ),
    "Expert committee reviews.": ("专家委员会评审。", "專家委員會審查。"),
    "Export sessions and journal summaries": (
        "导出场次和日记摘要",
        "匯出場次和日記摘要",
    ),
    "GRDB.swift. Copyright © Gwendal Roué.": (
        "GRDB.swift。版权所有 © Gwendal Roué。",
        "GRDB.swift。版權所有 © Gwendal Roué。",
    ),
    "Star Nest, which the Kaleidoscope skin's light follows. Copyright © Pablo Roman Andrioli.": (
        "Star Nest，万花筒皮肤的光效以其为蓝本。版权所有 © Pablo Roman Andrioli。",
        "Star Nest，萬花筒外觀的光效以其為藍本。版權所有 © Pablo Roman Andrioli。",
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
    "Likely to matter": ("可能有影响", "可能有影響"),
    "Logged, but the model has no data for these, so they are left out: %@.": (
        "已记录，但模型没有这些的数据，因此未计入：%@。",
        "已記錄，但模型沒有這些的資料，因此未計入：%@。",
    ),
    "Meds, by class.": ("药物，按类别。", "藥物，依類別。"),
    "Methadone's half-life is long and variable, and its effect on breathing peaks later than its pain relief. CDC publishes a single population factor for it; Piru shows no figure.": (
        "美沙酮的半衰期长且变异大，它对呼吸的作用峰值晚于镇痛的峰值。CDC 只为它发布了一个群体换算系数；Piru 不显示数值。",
        "美沙冬的半衰期長且變異大，它對呼吸的作用峰值晚於止痛的峰值。CDC 只為它發布了一個族群換算係數；Piru 不顯示數值。",
    ),
    "Modeled": ("模型推算", "模型推算"),
    "Modeled Tolerance": ("模型推算耐受", "模型推算耐受"),
    "Modeled Tolerance & Receptors": ("模型推算耐受与受体", "模型推算耐受與受體"),
    "Modeled as Active": (
        "模型估计仍在起效",
        "模型估計仍在起效",
    ),
    "Modeled combined load across your logged GABAergics, relative to your recent peak.": (
        "你记录的 GABA 能物质的模型推算合并负荷，相对于你近期的峰值。",
        "你記錄的 GABA 能物質的模型推算合併負荷，相對於你近期的峰值。",
    ),
    "Modeled combined load across your logged GABAergics, relative to your recent peak. Alcohol is included; it loads the receptor at a different site.": (
        "你记录的 GABA 能物质的模型推算合并负荷，相对于你近期的峰值。酒精也计入其中；它作用于受体的另一个位点。",
        "你記錄的 GABA 能物質的模型推算合併負荷，相對於你近期的峰值。酒精也計入其中；它作用於受體的另一個位點。",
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
    "Modeled tolerance by mechanism": ("按机制分的模型推算耐受", "按機制分的模型推算耐受"),
    "Modeled tolerance over time": ("模型推算耐受随时间的变化", "模型推算耐受隨時間的變化"),
    "No account": ("无需账户", "無需帳號"),
    "No ads or trackers": ("无广告、无追踪器", "無廣告、無追蹤程式"),
    "No dosing is shown here. What follows is for recognition and reference only.": (
        "此处不显示剂量。以下内容仅供辨识和参考。",
        "此處不顯示劑量。以下內容僅供辨識和參考。",
    ),
    "No sign-up, and no Piru server that receives your journal.": (
        "无需注册，也没有任何接收你日记的 Piru 服务器。",
        "無需註冊，也沒有任何接收你日記的 Piru 伺服器。",
    ),
    "Not modeled": ("未纳入模型", "未納入模型"),
    "Nothing in Piru encourages or facilitates the use, acquisition or possession of any substance, and you alone are responsible for complying with the laws that apply to you. Piru is for adults 18 and over. Use of Piru is subject to the Terms of Use.": (
        "Piru 中没有任何内容鼓励或便利任何物质的使用、获取或持有，遵守适用于你的法律完全由你自己负责。Piru 供 18 岁及以上的成年人使用。使用 Piru 须遵守《使用条款》。",
        "Piru 中沒有任何內容鼓勵或便利任何物質的使用、取得或持有，遵守適用於你的法律完全由你自己負責。Piru 供 18 歲及以上的成年人使用。使用 Piru 須遵守《使用條款》。",
    ),
    "Nothing modeled.": ("没有模型推算的内容。", "沒有模型推算的內容。"),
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
    "Piru is a personal record and a general reference, provided as is and without warranty of any kind. It is not medical advice and not a medical device, and it is not for diagnosis, treatment, dosing decisions or emergencies.": (
        "Piru 是一份个人记录和一份通用参考，按原样提供，不附带任何形式的保证。它不是医疗建议，也不是医疗器械，不用于诊断、治疗、剂量决策或紧急情况。",
        "Piru 是一份個人紀錄和一份通用參考，按原樣提供，不附帶任何形式的保證。它不是醫療建議，也不是醫療器材，不用於診斷、治療、劑量決策或緊急情況。",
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
    "Replacing your data on restore takes a recoverable snapshot first.": (
        "恢复时替换你的数据之前，会先做一份可恢复的快照。",
        "還原時取代你的資料之前，會先做一份可還原的快照。",
    ),
    "Restores keep a snapshot": ("恢复会保留快照", "還原會保留快照"),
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
    "Show your body weight and heart rate from Health alongside your journal entries, on the session timeline.": (
        "在场次时间线上，把“健康”中的体重和心率与你的日记记录并排显示。",
        "在場次時間軸上，把「健康」中的體重和心率與你的日記記錄並排顯示。",
    ),
    "Shows your body weight, heart rate, blood pressure and workouts from Health alongside your journal. Change what Piru can see in the Health app's settings.": (
        "把“健康”中的体重、心率、血压和锻炼与你的日记并排显示。可在“健康”App 的设置中更改 Piru 能看到的内容。",
        "把「健康」中的體重、心率、血壓和體能訓練與你的日記並排顯示。可在「健康」App 的設定中更改 Piru 能看到的內容。",
    ),
    "Shows your heart rate and blood pressure on each session's timeline. If something didn't connect (blood pressure especially, which iOS doesn't always prompt for), open **Settings ▸ Privacy & Security ▸ Health ▸ Piru** and turn it on there.": (
        "在每个场次的时间线上显示你的心率和血压。如果有项目没连上（尤其是血压，iOS 并不总会为它弹出询问），请打开 **设置 ▸ 隐私与安全性 ▸ 健康 ▸ Piru**，在那里开启。",
        "在每個場次的時間軸上顯示你的心率和血壓。如果有項目沒連上（尤其是血壓，iOS 並不總會為它跳出詢問），請開啟 **設定 ▸ 隱私權與安全性 ▸ 健康 ▸ Piru**，在那裡開啟。",
    ),
    "Sit or lie down so a fall can't happen. Fainting, or dizziness with chest pain, is a reason to get help now.": (
        "坐下或躺下，让摔倒无从发生。昏厥，或头晕伴胸痛，应当立刻求助。",
        "坐下或躺下，讓摔倒無從發生。昏厥，或頭暈伴胸痛，應當立刻求助。",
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
    "Stored in the app on this device, and in any device or iCloud backup your settings make of it. Anyone who can unlock the device can read it.": (
        "存储在本设备的应用内，以及你的设置为它所做的任何设备备份或 iCloud 备份中。任何能解锁这台设备的人都能读到它。",
        "儲存在本裝置的 App 內，以及你的設定為它所做的任何裝置備份或 iCloud 備份中。任何能解鎖這台裝置的人都能讀到它。",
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
    "The modeled level from now, fading over the days shown.": (
        "从现在起的模型推算水平，在所示的天数内逐渐衰减。",
        "從現在起的模型推算水平，在所示的天數內逐漸衰減。",
    ),
    "This class can block the signal to the bladder. Not being able to pass urine at all is a reason to get help now rather than wait for the timeline.": (
        "该类药物可能阻断通往膀胱的信号。完全排不出尿，应当立刻求助，而不是等时间线走完。",
        "該類藥物可能阻斷通往膀胱的訊號。完全排不出尿，應當立刻求助，而不是等時間軸走完。",
    ),
    "This deletes your journal, profile, schedules, inventory, custom presets and local recovery copies. Your Watch clears its copy when it reconnects. Exported files, Apple Health records and device backups are not affected.": (
        "这会删除日志、个人资料、计划、库存、自定义预设和本地恢复副本。Watch 会在重新连接后清除其副本。已导出的文件、Apple 健康记录和设备备份不受影响。",
        "這會刪除日誌、個人資料、排程、庫存、自訂預設和本機復原副本。Watch 會在重新連線後清除其副本。已匯出的檔案、Apple 健康記錄和裝置備份不受影響。",
    ),
    "Tolerance plus physical dependence; stopping abruptly after heavy regular use can be dangerous.": (
        "既有耐受，也有躯体依赖；长期大量规律使用后突然停用可能有危险。",
        "既有耐受，也有生理依賴；長期大量規律使用後突然停用可能有危險。",
    ),
    "Total taken this range, in each substance's common-dose unit": (
        "本区间的总摄入量，以各物质的常用剂量单位计",
        "本區間的總攝入量，以各物質的常用劑量單位計",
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
    "Unlikely to dominate": ("不太可能占主导", "不太可能佔主導"),
    "Used only when you connect it, for display beside your journal.": (
        "仅在你连接之后使用，用于在你的日记旁显示。",
        "僅在你連接之後使用，用於在你的日記旁顯示。",
    ),
    "Water reminders timed from your entry.": (
        "以你的记录时间为起点的饮水提醒。",
        "以你的記錄時間為起點的喝水提醒。",
    ),
    "Where your journal lives": (
        "你的日记存放在哪里",
        "你的日記存放在哪裡",
    ),
    "With daily phenibut or F-phenibut, dependence develops within weeks and withdrawal can be protracted.": (
        "每日使用菲尼布特或 F-菲尼布特，数周内就会形成依赖，戒断可能迁延很久。",
        "每日使用菲尼布特或 F-菲尼布特，數週內就會形成依賴，戒斷可能遷延很久。",
    ),
    "Your entries, your meds and dose trends, as one document": (
        "你的记录、用药和剂量趋势，汇总为一份文档",
        "你的記錄、用藥和劑量趨勢，彙整為一份文件",
    ),
    "Your journal is stored in the app on this device.": (
        "你的日记存储在本设备的应用内。",
        "你的日記儲存在本裝置的 App 內。",
    ),
    "substance.wiki": ("substance.wiki", "substance.wiki"),
    "swift-collections and swift-async-algorithms. Copyright © Apple Inc. and the Swift project authors.": (
        "swift-collections 和 swift-async-algorithms。版权所有 © Apple Inc. 和 Swift 项目作者。",
        "swift-collections 和 swift-async-algorithms。版權所有 © Apple Inc. 和 Swift 專案作者。",
    ),
    "Record an entry": ("添加记录", "新增記錄"),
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
    "Nothing Staged": ("尚无暂存剂量", "尚無暫存劑量"),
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
    "Shows the remaining entries": ("显示其余记录", "顯示其餘記錄"),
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
    "Keeps supplement entries, and doses logged from a Quiet med, out of the Journal.": (
        "膳食补充剂的记录，以及记为静默用药的剂量，不在日记中显示。",
        "膳食補充劑的記錄，以及記為靜默用藥的劑量，不在日記中顯示。",
    ),
    "Hide Meds & Other Classes": ("隐藏药品及其他类别", "隱藏藥品及其他類別"),
    "Keeps Peptides, Mind & Cognition, Pharmaceuticals, and Other / Miscellaneous entries out of the Journal.": (
        "肽类、精神与认知、药品以及其他 / 杂项的记录不在日记中显示。",
        "肽類、精神與認知、藥品以及其他 / 雜項的記錄不在日記中顯示。",
    ),
    "Hidden entries stay recorded, and Search, exports, and the rest of Insights still include them. Insights ▸ Usage never counts supplements or doses logged from a Quiet med, and leaves out the meds hidden here. Activity still charts them under their own class, a Quiet med's doses under Supplement.": (
        "隐藏的记录仍会保留，搜索、导出和洞察的其他部分依然包含它们。“洞察 ▸ 使用”从不计入膳食补充剂和记为静默用药的剂量，也不计入这里隐藏的药品；“活动”中仍按各自类别显示它们，记为静默用药的剂量显示在“膳食补充剂”下。",
        "隱藏的記錄仍會保留，搜尋、匯出和洞察的其他部分依然包含它們。「洞察 ▸ 使用」從不計入膳食補充劑和記為靜默用藥的劑量，也不計入這裡隱藏的藥品；「活動」中仍按各自類別顯示它們，記為靜默用藥的劑量顯示在「膳食補充劑」下。",
    ),
    "Shows morning and evening doses as two halves of each day. When off, a dose logged at any time counts toward the whole day.": (
        "把早间和晚间剂量显示为每天的两半。关闭后，当天任何时间记录的剂量都计入整天。",
        "把早間和晚間劑量顯示為每天的兩半。關閉後，當天任何時間記錄的劑量都計入整天。",
    ),
    "Combine repeated entries for the same substance into one curve. When off, each entry has its own curve.": (
        "将同一物质的重复记录合并为一条曲线。关闭时，每条记录各有一条曲线。",
        "將同一物質的重複記錄合併為一條曲線。關閉時，每筆記錄各有一條曲線。",
    ),
    "Entries before this hour count toward the previous day. Set to 12 AM for standard calendar days.": (
        "此时间之前的记录计入前一天。设为 12 AM 即按标准日历日。",
        "此時間之前的記錄計入前一天。設為 12 AM 即按標準日曆日。",
    ),
    "Entries recorded per day over the past two weeks": (
        "过去两周每天添加的记录",
        "過去兩週每天新增的記錄",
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
    "Each entry appears on the timeline, showing overlaps and when the model estimates the effects will fade.": (
        "每条记录都会显示在时间线上，呈现重叠情况和模型估计的效应消退时间。",
        "每筆記錄都會顯示在時間線上，呈現重疊情況和模型估計的效應消退時間。",
    ),
    "Tap the + button to record your first entry. Tips explain the other features as you use them.": (
        "点按 + 按钮添加第一条记录。使用其他功能时会有提示说明。",
        "點按 + 按鈕新增第一筆記錄。使用其他功能時會有提示說明。",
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
    "Cumulative amount warnings use your logged entries and reference ranges. Coverage is incomplete.": (
        "累计用量警告基于你的记录和参考范围，覆盖并不完整。",
        "累計用量警告基於你的記錄和參考範圍，涵蓋並不完整。",
    ),
    "Keep substances in a fixed order. When off, recording an entry moves its substance to the front.": (
        "保持物质顺序固定。关闭后，添加记录会将对应物质移到最前。",
        "保持物質順序固定。關閉後，新增記錄會將對應物質移到最前。",
    ),
    "Reminders and adherence tracking stop. Existing entries stay in your journal.": (
        "提醒和依从性追踪将停止。已有记录仍保留在日记中。",
        "提醒和依從性追蹤將停止。已有記錄仍保留在日記中。",
    ),
    "Checked off by an entry for the same substance and route.": (
        "添加同一物质、同一途径的记录即可勾选。",
        "新增同一物質、同一途徑的記錄即可勾選。",
    ),
    "These appear in the “When” menu when recording an entry, alongside Now and the full date picker. Swipe to remove, drag to reorder.": (
        "这些选项显示在添加记录时的“何时”菜单中，与“现在”和完整日期选择器并列。滑动移除，拖动排序。",
        "這些選項顯示在新增記錄時的「何時」選單中，與「現在」和完整日期選擇器並列。滑動移除，拖動排序。",
    ),
    "Deletes journal records, profile, schedules, inventory, custom presets and local recovery copies. Watch deletion takes effect when it reconnects.": (
        "删除日志记录、个人资料、计划、库存、自定义预设和本地恢复副本。Watch 上的删除会在重新连接后生效。",
        "刪除日誌記錄、個人資料、排程、庫存、自訂預設和本機復原副本。Watch 上的刪除會在重新連線後生效。",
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
    "Reference table": ("参考表", "參考表"),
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
    "Feeling and energy curves based on the entries this model supports.": (
        "根据模型支持的记录估计感受与精力曲线。",
        "根據模型支援的記錄估計感受與精力曲線。",
    ),
    "Estimates become less reliable as more entries and substances are combined.": (
        "合并的记录和物质越多，估计结果越不可靠。",
        "合併的記錄和物質越多，估計結果越不可靠。",
    ),
    "Model estimates, not measurements of your response.": (
        "模型估计，并非对你实际反应的测量。",
        "模型估計，並非對你實際反應的測量。",
    ),
    "The model combines estimated stimulant, serotonin and opioid effects with an adaptation term. It uses changes in modeled dopamine activity to approximate the shape of the curve.": (
        "模型将估计的兴奋、血清素和阿片类效应与适应项结合，使用模拟的多巴胺活性变化近似绘制曲线。",
        "模型將估計的興奮、血清素和鴉片類效應與適應項結合，使用模擬的多巴胺活性變化近似繪製曲線。",
    ),
    "The model combines estimated activating and sedating effects over time.": (
        "模型结合随时间变化的激活与镇静效应估计。",
        "模型結合隨時間變化的活化與鎮靜效應估計。",
    ),
    "These curves illustrate model assumptions. They do not measure your feelings, energy, impairment or physical safety. Individual responses and combinations may differ substantially.": (
        "这些曲线用于展示模型假设，并不测量你的感受、精力、功能受损程度或身体安全状况。个体反应和组合效应可能有很大差异。",
        "這些曲線用於展示模型假設，並不測量你的感受、精力、功能受損程度或身體安全狀況。個體反應和組合效應可能有很大差異。",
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
    "Ki ceiling": ("Ki 上限", "Ki 上限"),
    "New tag": ("新标签", "新標籤"),
    # Quick-log meal chip
    "^[%lld dose](inflect: true)": ("%lld 份剂量", "%lld 份劑量"),
    "^[%lld staged dose](inflect: true)": ("已暂存 %lld 份剂量", "已暫存 %lld 份劑量"),
    "Shows the staged doses": ("显示已暂存的剂量", "顯示已暫存的劑量"),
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
    "Skip, which runs Piru's Swift code on Android. Piru's changes to it are in android/vendor in its repository.": (
        "Skip，在 Android 上运行 Piru 的 Swift 代码。Piru 对它的修改位于其代码库的 android/vendor 中。",
        "Skip，在 Android 上執行 Piru 的 Swift 程式碼。Piru 對它的修改位於其程式庫的 android/vendor 中。",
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
    "This half-life is out of range: projections take 1 minute to 10 years.": (
        "这个半衰期超出范围：可推算的范围是 1 分钟到 10 年。",
        "這個半衰期超出範圍：可推算的範圍是 1 分鐘到 10 年。",
    ),
    "This interval is out of range: projections take 1 minute to 1 year.": (
        "这个用药间隔超出范围：可推算的范围是 1 分钟到 1 年。",
        "這個用藥間隔超出範圍：可推算的範圍是 1 分鐘到 1 年。",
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
    "Get help with the app or send your suggestions on our Discord server.": (
        "在我们的 Discord 服务器上获取应用帮助，或提出你的建议。",
        "在我們的 Discord 伺服器上取得應用程式協助，或提出你的建議。",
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
    "Opens Piru with a dose staged in the quick log, ready to review and save.": (
        "打开 Piru，在快速记录中放好一份剂量，供你检查并保存。",
        "開啟 Piru，在快速記錄中放好一份劑量，供你檢查並儲存。",
    ),
    "Leave empty to open the dose editor on the usual dose.": (
        "留空则在常用剂量上打开剂量编辑器。",
        "留空則在常用劑量上開啟劑量編輯器。",
    ),
    "The substance's usual unit for the route when empty.": (
        "留空时使用该物质在此途径的常用单位。",
        "留空時使用該物質在此途徑的常用單位。",
    ),
    "The substance's usual route when empty.": (
        "留空时使用该物质的常用途径。",
        "留空時使用該物質的常用途徑。",
    ),
    "Now when empty.": ("留空即为现在。", "留空即為現在。"),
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
    "Piru does not know a substance named “%@”.": (
        "Piru 不认识名为“%@”的物质。",
        "Piru 不認識名為「%@」的物質。",
    ),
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
    "No date in the file settles which number is the day, so dates are read as %@.": (
        "文件中没有日期能确定哪个数字是日，因此日期按 %@ 读取。",
        "檔案中沒有日期能確定哪個數字是日，因此日期按 %@ 讀取。",
    ),
    "Dates disagree on their order: %lld read day first, %lld month first. Check the date order.": (
        "日期顺序不一致：%lld 个日在前，%lld 个月在前。请检查日期顺序。",
        "日期順序不一致：%lld 個日在前，%lld 個月在前。請檢查日期順序。",
    ),
    "Not in Piru's library, kept as written: %@.": (
        "不在 Piru 物质库中，按原文保留：%@。",
        "不在 Piru 物質庫中，按原文保留：%@。",
    ),
    "Latitude and longitude are read the other way round, because the sheet's own map links put them that way.": (
        "纬度和经度按相反顺序读取，因为表格自带的地图链接就是这样排列的。",
        "緯度和經度按相反順序讀取，因為表格自帶的地圖連結就是這樣排列的。",
    ),
    "Latitude and longitude are read the other way round, because the latitude column has values past 90°.": (
        "纬度和经度按相反顺序读取，因为纬度列中有超过 90° 的数值。",
        "緯度和經度按相反順序讀取，因為緯度欄中有超過 90° 的數值。",
    ),
    "Latitude and longitude are read the other way round.": (
        "纬度和经度按相反顺序读取。",
        "緯度和經度按相反順序讀取。",
    ),
    "Coordinates outside the map were left off: rows %@.": (
        "超出地图范围的坐标未导入：第 %@ 行。",
        "超出地圖範圍的座標未匯入：第 %@ 列。",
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
    "The sheet's map links put latitude and longitude the other way round from its column labels.": (
        "表格的地图链接中纬度和经度的顺序与列标题相反。",
        "表格的地圖連結中緯度和經度的順序與欄標題相反。",
    ),
    "The latitude column has values past 90°, which only a longitude can have.": (
        "纬度列中有超过 90° 的数值，只有经度才可能这样。",
        "緯度欄中有超過 90° 的數值，只有經度才可能這樣。",
    ),
    "Turn this on if places land in the wrong part of the world.": (
        "如果地点出现在世界上错误的位置，请打开此项。",
        "如果地點出現在世界上錯誤的位置，請開啟此項。",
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
    "Bring in a dose log you kept in Google Sheets, Excel or Numbers. Export it as CSV, then choose the file. Piru reads its columns and shows you what it found before anything is saved.": (
        "把你在 Google 表格、Excel 或 Numbers 中记录的剂量日志带进来。先将其导出为 CSV，再选择该文件。Piru 会读取各列，并在保存任何内容之前向你展示识别结果。",
        "把你在 Google 試算表、Excel 或 Numbers 中記錄的劑量日誌帶進來。先將其匯出為 CSV，再選擇該檔案。Piru 會讀取各欄，並在儲存任何內容之前向你展示辨識結果。",
    ),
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
    "No date in this file settles which number is the day. Check a date you know.": (
        "文件中没有日期能确定哪个数字是日。请对照一个你确定的日期检查。",
        "檔案中沒有日期能確定哪個數字是日。請對照一個你確定的日期檢查。",
    ),
    "Dates in this file disagree on their order. The more common one is chosen.": (
        "文件中的日期顺序不一致，已选择较常见的一种。",
        "檔案中的日期順序不一致，已選擇較常見的一種。",
    ),
    "Swap Latitude and Longitude": ("交换纬度和经度", "交換緯度和經度"),
    "Decimal Mark": ("小数点符号", "小數點符號"),
    "Comma (1,5)": ("逗号（1,5）", "逗號（1,5）"),
    "Point (1.5)": ("句点（1.5）", "句點（1.5）"),
    "“%@” could be a decimal or a number in thousands. Choose the decimal mark this file uses.": (
        "“%@”既可能是小数，也可能是带千位分隔符的数。请选择这个文件使用的小数点符号。",
        "「%@」既可能是小數，也可能是帶千位分隔符號的數。請選擇這個檔案使用的小數點符號。",
    ),
    "Numbers like 1,250 read as a decimal or in thousands. They are read with a decimal comma, so 1,250 is 1.25. Check the decimal mark: rows %@.": (
        "像 1,250 这样的数既可读作小数，也可读作千位。这些数按小数逗号读取，即 1,250 为 1.25。请检查小数点符号：第 %@ 行。",
        "像 1,250 這樣的數既可讀作小數，也可讀作千位。這些數按小數逗號讀取，即 1,250 為 1.25。請檢查小數點符號：第 %@ 列。",
    ),
    "Numbers like 1,250 read as a decimal or in thousands. They are read with a decimal point, so 1,250 is 1250. Check the decimal mark: rows %@.": (
        "像 1,250 这样的数既可读作小数，也可读作千位。这些数按小数点读取，即 1,250 为 1250。请检查小数点符号：第 %@ 行。",
        "像 1,250 這樣的數既可讀作小數，也可讀作千位。這些數按小數點讀取，即 1,250 為 1250。請檢查小數點符號：第 %@ 列。",
    ),
    "Doses to import": ("待导入的剂量", "待匯入的劑量"),
    "Rows left out": ("未导入的行", "未匯入的列"),
    "Rows read": ("已读取的行", "已讀取的列"),
    "Nothing is saved until you tap Import.": (
        "轻点“导入”之前不会保存任何内容。",
        "點一下「匯入」之前不會儲存任何內容。",
    ),
    "Worth Checking": ("值得检查", "值得檢查"),
    "First Doses": ("前几条剂量", "前幾筆劑量"),
    "Left Out": ("未导入", "未匯入"),
    "And %lld more.": ("另有 %lld 条。", "另有 %lld 筆。"),
    "Map location": ("地图位置", "地圖位置"),
    "Import Spreadsheet…": ("导入电子表格…", "匯入試算表…"),
    "A CSV or TSV dose log from Google Sheets, Excel or Numbers": (
        "来自 Google 表格、Excel 或 Numbers 的 CSV 或 TSV 剂量日志",
        "來自 Google 試算表、Excel 或 Numbers 的 CSV 或 TSV 劑量日誌",
    ),
    "Spreadsheet (CSV)": ("电子表格（CSV）", "試算表（CSV）"),
    "One row per dose, for Excel, Numbers or Google Sheets. Imports back into Piru": (
        "每个剂量一行，可用于 Excel、Numbers 或 Google 表格，也能再导入 Piru",
        "每個劑量一列，可用於 Excel、Numbers 或 Google 試算表，也能再匯入 Piru",
    ),
    "Piru, PsychonautWiki, a spreadsheet, or an encrypted backup": (
        "Piru、PsychonautWiki、电子表格或加密备份",
        "Piru、PsychonautWiki、試算表或加密備份",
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
    "System uses your device’s language. Widgets switch at their next refresh.": (
        "“跟随系统”使用设备的语言。小组件会在下次刷新时切换。",
        "「跟隨系統」使用裝置的語言。小工具會在下次重新整理時切換。",
    ),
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
    "Each profile is its own journal. Deleting one deletes its journal.": (
        "每个个人资料都有自己的日记。删除个人资料会一并删除其日记。",
        "每個個人檔案都有自己的日記。刪除個人檔案會一併刪除其日記。",
    ),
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
    "%@'s journal goes with the profile: every dose, session, note and med logged for them.": (
        "%@的日记会随个人资料一起删除：为其记录的所有剂量、场次、笔记和药物。",
        "%@的日記會隨個人檔案一起刪除：為其記錄的所有劑量、場次、筆記和藥物。",
    ),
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
    "Record for %@": ("为%@添加记录", "為%@新增記錄"),
    "Record %lld Entries for %@": ("为%2$@添加 %1$lld 条记录", "為%2$@新增 %1$lld 筆記錄"),
    "Put each person's doses in": ("将每个人的剂量放入", "將每個人的劑量放入"),
    "Doses taken together become one shared session per person. A person set to Skip is left out.": (
        "一起服用的剂量会在每个人的日记中各成为一个共享场次。设为跳过的人不会导入。",
        "一起服用的劑量會在每個人的日記中各成為一個共享場次。設為跳過的人不會匯入。",
    ),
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
    "Everyone puts every profile's doses in one file, each under its person's name.": (
        "所有人：将每个个人资料的剂量放进同一个文件，并各自标上其名字。",
        "所有人：將每個個人檔案的劑量放進同一個檔案，並各自標上其名字。",
    ),
    "Everyone puts every profile's journal in one file. Importing it brings each one back as its own profile.": (
        "所有人：将每个个人资料的日记放进同一个文件。导入后，每一份都会恢复为各自的个人资料。",
        "所有人：將每個個人檔案的日記放進同一個檔案。匯入後，每一份都會恢復為各自的個人檔案。",
    ),
    "Profiles match by ID, so a renamed profile is still the same person. Pick how each one comes back.": (
        "个人资料按 ID 匹配，所以改了名的个人资料仍是同一个人。请选择每一个要如何恢复。",
        "個人檔案依 ID 比對，所以改了名的個人檔案仍是同一個人。請選擇每一個要如何還原。",
    ),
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
    "This share was made by a newer Piru. Update to open it.": (
        "这份分享来自更新版本的 Piru。请更新后再打开。",
        "這份分享來自更新版本的 Piru。請更新後再打開。",
    ),
    "This share came from one of your own journals.": (
        "这份分享来自你自己的某个日记。",
        "這份分享來自你自己的某個日記。",
    ),
    "%@'s code has changed since you paired. Scan their code again to keep sharing.": (
        "自配对以来，%@的配对码已改变。请再次扫描对方的配对码以继续分享。",
        "自配對以來，%@的配對碼已改變。請再次掃描對方的配對碼以繼續分享。",
    ),
    "That's your own code. Scan the other person's.": (
        "这是你自己的配对码。请扫描对方的。",
        "這是你自己的配對碼。請掃描對方的。",
    ),
    "Your pairing code": ("你的配对码", "你的配對碼"),
    "They scan this code, and you scan theirs.": (
        "对方扫描这个码，你扫描对方的码。",
        "對方掃描這個碼，你掃描對方的碼。",
    ),
    "Scan Their Code": ("扫描对方的配对码", "掃描對方的配對碼"),
    "Scan from Photo": ("从照片扫描", "從照片掃描"),
    "Paste Link": ("粘贴链接", "貼上連結"),
    "Share Link": ("分享链接", "分享連結"),
    "Change Your Name": ("更改你的名字", "更改你的名字"),
    "A photo of their code or their link works too. After pairing, compare check codes to be sure it's theirs.": (
        "对方配对码的照片或链接也可以。配对后，核对校验码，确认它确实是对方的。",
        "對方配對碼的照片或連結也可以。配對後，核對檢查碼，確認它確實是對方的。",
    ),
    "The other person sees this name beside your sessions. A new name reaches them with the next session you send.": (
        "对方会在你的场次旁看到这个名字。新名字会随你发送的下一个场次传给对方。",
        "對方會在你的場次旁看到這個名字。新名字會隨你傳送的下一個場次傳給對方。",
    ),
    "No Pairing Code Found": ("未找到配对码", "找不到配對碼"),
    "This picture has no Piru pairing code in it.": (
        "这张图片里没有 Piru 配对码。",
        "這張圖片裡沒有 Piru 配對碼。",
    ),
    "The copied text has no Piru pairing link in it.": (
        "复制的文本里没有 Piru 配对链接。",
        "拷貝的文字裡沒有 Piru 配對連結。",
    ),
    "Check Code": ("校验码", "檢查碼"),
    "Compare this with the code on %@'s phone, in person or on a call. If they match, nobody swapped your codes on the way.": (
        "当面或通话时，把它和%@手机上的校验码对照。两者一致，就说明你们的配对码在传递途中没有被调换。",
        "當面或通話時，把它和%@手機上的檢查碼對照。兩者一致，就表示你們的配對碼在傳遞途中沒有被調換。",
    ),
    "Pair": ("配对", "配對"),
    "Piru couldn't make a pairing code: the Keychain is locked or unavailable.": (
        "Piru 无法生成配对码：钥匙串已锁定或不可用。",
        "Piru 無法產生配對碼：鑰匙圈已鎖定或無法使用。",
    ),
    "Scanner Unavailable": ("扫描器不可用", "掃描器無法使用"),
    "Point the Camera app at their code instead. It opens in Piru.": (
        "改用“相机”App 对准对方的配对码，它会在 Piru 中打开。",
        "改用「相機」App 對準對方的配對碼，它會在 Piru 中打開。",
    ),
    "Pair with someone first: you each scan the other's code, once, in person.": (
        "请先配对：你们当面互相扫描一次对方的配对码。",
        "請先配對：你們當面互相掃描一次對方的配對碼。",
    ),
    "Sends your doses, notes and body weight from this session, sealed so only they can open it.": (
        "发送你在此场次中的剂量、备注和体重，经过加密，只有对方能打开。",
        "傳送你在此場次中的劑量、備註和體重，經過加密，只有對方能打開。",
    ),
    "Pair with Someone": ("与他人配对", "與他人配對"),
    "Share With": ("分享给", "分享給"),
    "Share With…": ("分享给…", "分享給…"),
    "Piru Session": ("Piru 场次", "Piru 場次"),
    "Send": ("发送", "傳送"),
    "Paired %@": ("%@配对", "%@配對"),
    "Unpair": ("取消配对", "取消配對"),
    "People": ("其他人", "其他人"),
    "People on other phones you share sessions with. Unpairing removes the sessions they sent.": (
        "在其他手机上与你分享场次的人。取消配对会移除他们发来的场次。",
        "在其他手機上與你分享場次的人。取消配對會移除他們傳來的場次。",
    ),
    "Unpair %@?": ("取消与%@的配对？", "取消與%@的配對？"),
    "The sessions %@ sent are removed from this phone.": (
        "%@发来的场次会从这台手机上移除。",
        "%@傳來的場次會從這支手機上移除。",
    ),
    "Couldn't Open": ("无法打开", "無法開啟"),
    "Nothing Here": ("这里什么都没有", "這裡什麼都沒有"),
    "Pair with %@?": ("与%@配对？", "與%@配對？"),
    "You'll be able to send each other sessions. Each of you sees only what the other sends.": (
        "你们将能互相发送场次。每个人只能看到对方发来的内容。",
        "你們將能互相傳送場次。每個人只能看到對方傳來的內容。",
    ),
    "Paired with %@": ("已与%@配对", "已與%@配對"),
    "If %@ hasn't scanned your code yet, show it now so they can send you sessions too.": (
        "如果%@还没扫描你的配对码，现在给对方看，让对方也能给你发送场次。",
        "如果%@還沒掃描你的配對碼，現在給對方看，讓對方也能傳送場次給你。",
    ),
    "Show Your Code": ("显示你的配对码", "顯示你的配對碼"),
    "Paired": ("已配对", "已配對"),
    "%@ shared a session": ("%@分享了一个场次", "%@分享了一個場次"),
    "Add to Your Journal": ("添加到你的日记", "加入你的日記"),
    "You haven't paired with %@. Adding pairs you, so you can share back.": (
        "你还没有与%@配对。添加后即完成配对，你也可以回传分享。",
        "你還沒有與%@配對。加入後即完成配對，你也可以回傳分享。",
    ),
    "Shows beside your session from the same time. Their doses stay out of your own curves and stats.": (
        "会显示在你同一时间的场次旁边。对方的剂量不会进入你自己的曲线和统计。",
        "會顯示在你同一時間的場次旁邊。對方的劑量不會進入你自己的曲線和統計。",
    ),
    "Shared Session": ("共享场次", "共享場次"),
    "Added %@'s session": ("已添加%@的场次", "已加入%@的場次"),
    "You logged nothing around then. Once you do, ask %@ to send it again.": (
        "你在那段时间前后没有记录。记录后，请%@再发送一次。",
        "你在那段時間前後沒有記錄。記錄後，請%@再傳送一次。",
    ),
    "It shows beside your session from the same time.": (
        "它会显示在你同一时间的场次旁边。",
        "它會顯示在你同一時間的場次旁邊。",
    ),
    "Open Session": ("打开场次", "開啟場次"),
    "Your name": ("你的名字", "你的名字"),
    "Save Name": ("保存名字", "儲存名字"),
    "Your Name": ("你的名字", "你的名字"),
    "The other person sees this name beside your sessions.": (
        "对方会在你的场次旁看到这个名字。",
        "對方會在你的場次旁看到這個名字。",
    ),
    "%@'s code has changed": ("%@的配对码已改变", "%@的配對碼已改變"),
    "Pair again only if %@ is with you and you scanned this from their phone. A code sent to you could be someone else's.": (
        "只有在%@就在你身边、且你是从对方手机上扫描的情况下，才重新配对。别人发给你的配对码可能属于其他人。",
        "只有在%@就在你身邊、且你是從對方手機上掃描的情況下，才重新配對。別人傳給你的配對碼可能屬於其他人。",
    ),
    "Pair Again": ("重新配对", "重新配對"),
    "Already paired with %@": ("已与%@配对", "已與%@配對"),
    "Nothing changes. Their name and picture update when they next send you a session.": (
        "不会有任何改变。对方下次给你发送场次时，名字和头像会随之更新。",
        "不會有任何改變。對方下次傳送場次給你時，名字和頭像會隨之更新。",
    ),
    "You already paired with %@": ("你已经与%@配对过", "你已經與%@配對過"),
    "This code is from a different phone. Pair only if %@ is with you and you scanned it from their phone, then compare check codes.": (
        "这个配对码来自另一部手机。只有在%@就在你身边、且你是从对方手机上扫描的情况下才配对，然后对照校验码。",
        "這個配對碼來自另一支手機。只有在%@就在你身邊、且你是從對方手機上掃描的情況下才配對，然後對照檢查碼。",
    ),
    "Pair Anyway": ("仍然配对", "仍然配對"),
    "This is from a different phone. Add it only if you know who sent it.": (
        "这来自另一部手机。只有在你知道是谁发送的情况下才添加。",
        "這來自另一支手機。只有在你知道是誰傳送的情況下才加入。",
    ),
    "If %@ already scanned your code, you're paired both ways. If not, show them yours.": (
        "如果%@已经扫描过你的配对码，你们就已双向配对。如果还没有，给对方看你的配对码。",
        "如果%@已經掃描過你的配對碼，你們就已雙向配對。如果還沒有，給對方看你的配對碼。",
    ),
    "The check code shows here once %@ sends you a session.": (
        "%@给你发送场次后，校验码会显示在这里。",
        "%@傳送場次給你後，檢查碼會顯示在這裡。",
    ),
    # Profiles: shared stock and your name
    "Shared with": ("共享对象", "共享對象"),
    "Their doses come off this stock too. Only you can change who shares it or delete it.": (
        "他们的剂量也会从这份库存中扣除。只有你可以更改共享对象或删除它。",
        "他們的劑量也會從這份庫存中扣除。只有你可以更改共享對象或刪除它。",
    ),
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
    "All time": ("全部时间", "全部時間"),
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
    "Blood level, in multiples of the peak after %@": (
        "血药浓度，以 %@ 后峰值的倍数表示",
        "血中濃度，以 %@ 後峰值的倍數表示",
    ),
    "by %@": ("最迟 %@", "最遲 %@"),
    "Ceiling": ("上限", "上限"),
    "Compared with no tolerance, in the model. The curves assume nothing more is logged. Under %@ counts as near baseline.": (
        "与无耐受相比，按模型计算。曲线假设不再记录任何剂量。低于 %@ 视为接近基线。",
        "與無耐受相比，按模型計算。曲線假設不再記錄任何劑量。低於 %@ 視為接近基線。",
    ),
    "Compared with no tolerance, in the model. The solid line projects your scheduled My Meds doses; the dashed line is the model with no further doses. Under %@ counts as near baseline.": (
        "与无耐受相比，按模型计算。实线按“我的药物”中的计划剂量推算；虚线为不再服用任何剂量时的模型。低于 %@ 视为接近基线。",
        "與無耐受相比，按模型計算。實線按「我的藥物」中的排程劑量推算；虛線為不再服用任何劑量時的模型。低於 %@ 視為接近基線。",
    ),
    "Daily dose, in multiples of the lowest one measured: %@ mg gabapentin, %@ mg pregabalin.": (
        "每日剂量，以测得最低剂量的倍数表示：加巴喷丁 %@ mg，普瑞巴林 %@ mg。",
        "每日劑量，以測得最低劑量的倍數表示：加巴噴丁 %@ mg，普瑞巴林 %@ mg。",
    ),
    "Each curve is a percentage of its own peak.": (
        "每条曲线以其自身峰值的百分比表示。",
        "每條曲線以其自身峰值的百分比表示。",
    ),
    "Floor": ("下限", "下限"),
    "Less effect from a usual dose": ("常用剂量的效果减弱程度", "常用劑量的效果減弱程度"),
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
    "No logged dose still counts toward a mechanism this model follows. The model sees only what is logged, so an empty screen says nothing about your actual tolerance.": (
        "已记录的剂量中没有仍计入本模型所追踪机制的。模型只能看到已记录的内容，因此这里为空并不代表你的实际耐受情况。",
        "已記錄的劑量中沒有仍計入本模型所追蹤機制的。模型只能看到已記錄的內容，因此這裡為空並不代表你的實際耐受情況。",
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
    "Settles near %@ on your My Meds schedule": (
        "按“我的药物”的计划，稳定在 %@ 左右",
        "按「我的藥物」的排程，穩定在 %@ 左右",
    ),
    "Share of the dose absorbed": ("剂量被吸收的比例", "劑量被吸收的比例"),
    "Showing %lld of %lld": ("显示 %2$lld 项中的 %1$lld 项", "顯示 %2$lld 項中的 %1$lld 項"),
    "Still falling at the end of the window on your My Meds schedule": (
        "按“我的药物”的计划，到时间窗结束时仍在下降",
        "按「我的藥物」的排程，到時間窗結束時仍在下降",
    ),
    "Still rising at the end of the window on your My Meds schedule": (
        "按“我的药物”的计划，到时间窗结束时仍在上升",
        "按「我的藥物」的排程，到時間窗結束時仍在上升",
    ),
    "The modeled level from now, fading over the time shown.": (
        "从现在起的模型水平，在所示时间内逐渐减弱。",
        "從現在起的模型水平，在所示時間內逐漸減弱。",
    ),
    "Tomorrow": ("明天", "明天"),
    "Total taken this range": ("此范围内的总摄入量", "此範圍內的總攝入量"),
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
    "Buy once, keep forever. Skins keep Piru independent: no ads, no subscription, and every feature free.": (
        "一次购买，永久拥有。皮肤让 Piru 保持独立：没有广告，没有订阅，所有功能免费。",
        "一次購買，永久擁有。皮膚讓 Piru 保持獨立：沒有廣告，沒有訂閱，所有功能免費。",
    ),
    "common or more": ("中等或以上", "中等或以上"),
    "Shows today's meds": ("显示今天的药物", "顯示今天的藥物"),
    # UI review fixes, 2026-11-23 (Specs/archive/ui-review-2026-11-20).
    "Entries recorded per day": ("每天添加的记录", "每天新增的記錄"),
    "substances": ("物质", "物質"),
    "per day": ("每日", "每日"),
    "Activity · %lld weeks": ("活动 · %lld 周", "活動 · %lld 週"),
    "%lld%% left": ("剩余 %lld%%", "剩餘 %lld%%"),
    "Modeled from your logged doses: receptor drive, not how you feel.": (
        "根据你记录的剂量推算：是受体驱动，不是你的感受。",
        "根據你記錄的劑量推算：是受體驅動，不是你的感受。",
    ),
    "before %@": ("%@ 之前", "%@ 之前"),
    "after %@": ("%@ 之后", "%@ 之後"),
    "Widgets switch at their next refresh.": (
        "小组件会在下次刷新时切换。",
        "小工具會在下次重新整理時切換。",
    ),
    "Help and suggestions": ("帮助与建议", "協助與建議"),
    "Substance colors, the timeline and charts stay the same.": (
        "物质颜色、时间轴和图表保持不变。",
        "物質顏色、時間軸和圖表保持不變。",
    ),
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
    "Shown From": ("显示来源", "顯示來源"),
    "Shulgin Scale": ("舒尔金量表", "舒爾金量表"),
    "The Idea": ("原理", "原理"),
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
    "Universal Recovery Basics": ("通用恢复基础", "通用恢復基礎"),
    "Heart rate on this graph": ("在此图表上显示心率", "在此圖表上顯示心率"),
    "Turn On": ("打开", "開啟"),
    "This device": ("本设备", "本裝置"),
    "Full supply": ("满量", "滿量"),
    "One dose": ("单次剂量", "單次劑量"),
    "Warn below": ("低于此值提醒", "低於此值提醒"),
    "Changing On hand is logged as a correction. 0 turns a row off.": (
        "修改“现有量”会记为一次校正。设为 0 即关闭该项。",
        "修改「現有量」會記為一次校正。設為 0 即關閉該項。",
    ),
    "Known risks for any combination": ("任意组合的已知风险", "任意組合的已知風險"),
    "Nothing flagged for what's active now": (
        "当前起效的物质之间未发现标记",
        "目前起效的物質之間未發現標記",
    ),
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
    "Your iPhone passcode doesn't open Piru.": (
        "iPhone 密码无法打开 Piru。",
        "iPhone 密碼無法打開 Piru。",
    ),
    "Your iPad passcode doesn't open Piru.": (
        "iPad 密码无法打开 Piru。",
        "iPad 密碼無法打開 Piru。",
    ),
    "Your Mac password doesn't open Piru.": ("Mac 密码无法打开 Piru。", "Mac 密碼無法打開 Piru。"),
    "Your phone's screen lock doesn't open Piru.": (
        "手机的锁屏密码无法打开 Piru。",
        "手機的螢幕鎖定密碼無法打開 Piru。",
    ),
    "Outside Piru": ("Piru 之外", "Piru 之外"),
    "Hide Details": ("隐藏详情", "隱藏詳細資訊"),
    "Blur in App Switcher": ("在 App 切换器中模糊", "在 App 切換器中模糊"),
    "Notifications, widgets and the Live Activity show the time, never what or how much.": (
        "通知、小组件和实时活动只显示时间，不显示内容和剂量。",
        "通知、小工具和即時動態只顯示時間，不顯示內容和劑量。",
    ),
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
    "That passcode is taken. Pick another.": (
        "这个密码已被使用，请换一个。",
        "這個密碼已被使用，請換一個。",
    ),
    "Couldn't save the passcode. Try again.": ("无法保存密码，请重试。", "無法儲存密碼，請重試。"),
    "Reminder": ("提醒", "提醒"),
    # Device backups
    "Files": ("文件", "檔案"),
    "Device Backups": ("设备备份", "裝置備份"),
    "Journal Left Out": ("不含日记", "不含日記"),
    "Journal Included": ("包含日记", "包含日記"),
    "Protect with a Passphrase Instead": ("改用口令保护", "改用通行碼保護"),
    "Use iCloud Keychain Instead": ("改用 iCloud 钥匙串", "改用 iCloud 鑰匙圈"),
    "Couldn't Change the Backup Key": ("无法更改备份密钥", "無法更改備份金鑰"),
    "Waiting for iCloud Keychain": ("正在等待 iCloud 钥匙串", "正在等待 iCloud 鑰匙圈"),
    "Restore Your Journal": ("恢复你的日记", "還原你的日記"),
    "Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.": (
        "你的日记在这台设备上 Piru 的加密备份里。用你的口令即可打开。",
        "你的日記在這部裝置上 Piru 的加密備份裡。用你的通行碼即可開啟。",
    ),
    "Piru couldn't read the backup on this device. It stays as it is, and no new backup replaces it until it opens.": (
        "Piru 无法读取这台设备上的备份。备份会保持原样，在它能打开之前，不会有新的备份替换它。",
        "Piru 無法讀取這部裝置上的備份。備份會維持原樣，在它能打開之前，不會有新的備份取代它。",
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
    "Seal When iPhone Locks": ("iPhone 锁定时封存", "iPhone 鎖定時封存"),
    "Seal When iPad Locks": ("iPad 锁定时封存", "iPad 鎖定時封存"),
    "Nothing reads your journal while iPhone is locked. Details stay hidden, and Apple Watch doses arrive after you unlock.": (
        "iPhone 锁定时，任何东西都无法读取你的日记。详情保持隐藏，Apple Watch 上记录的剂量会在你解锁后送达。",
        "iPhone 鎖定時，任何東西都無法讀取你的日記。詳細資訊保持隱藏，Apple Watch 上記錄的劑量會在你解鎖後送達。",
    ),
    "Nothing reads your journal while iPad is locked. Details stay hidden, and Apple Watch doses arrive after you unlock.": (
        "iPad 锁定时，任何东西都无法读取你的日记。详情保持隐藏，Apple Watch 上记录的剂量会在你解锁后送达。",
        "iPad 鎖定時，任何東西都無法讀取你的日記。詳細資訊保持隱藏，Apple Watch 上記錄的劑量會在你解鎖後送達。",
    ),
    # Device backups: opt-in, the backup key by hand
    "Keep Journal Out of Device Backups": ("设备备份不含日记", "裝置備份不含日記"),
    "Backups of this device carry your journal as it is. With this on, they carry Piru's encrypted backup of it instead.": (
        "这台设备的备份会原样包含你的日记。开启后，备份里改为存放 Piru 的加密备份。",
        "這部裝置的備份會原樣包含你的日記。開啟後，備份裡改為存放 Piru 的加密備份。",
    ),
    "Backups of this device carry Piru's encrypted backup in place of your journal. Its key travels in iCloud Keychain. With iCloud Keychain off, keep a copy of the key.": (
        "这台设备的备份存放的是 Piru 的加密备份，而不是你的日记。密钥通过 iCloud 钥匙串传递。如果 iCloud 钥匙串已关闭，请自行保存一份密钥。",
        "這部裝置的備份存放的是 Piru 的加密備份，而不是你的日記。金鑰透過 iCloud 鑰匙圈傳遞。如果 iCloud 鑰匙圈已關閉，請自行保存一份金鑰。",
    ),
    "Backups of this device carry Piru's encrypted backup in place of your journal. Your passphrase opens it.": (
        "这台设备的备份存放的是 Piru 的加密备份，而不是你的日记。用你的口令即可打开。",
        "這部裝置的備份存放的是 Piru 的加密備份，而不是你的日記。用你的通行碼即可打開。",
    ),
    "Your journal stays in backups of this device until Piru's encrypted backup can restore it on another one. Sign in to iCloud, or protect the backup with a passphrase.": (
        "在 Piru 的加密备份能够在另一台设备上恢复日记之前，日记会留在这台设备的备份里。请登录 iCloud，或用口令保护备份。",
        "在 Piru 的加密備份能夠在另一部裝置上還原日記之前，日記會留在這部裝置的備份裡。請登入 iCloud，或用通行碼保護備份。",
    ),
    "Backup Key": ("备份密钥", "備份金鑰"),
    "Show Backup Key": ("显示备份密钥", "顯示備份金鑰"),
    "Enter a Backup Key": ("输入备份密钥", "輸入備份金鑰"),
    "Enter the Backup Key": ("输入这份备份的密钥", "輸入這份備份的金鑰"),
    "Use Key": ("使用密钥", "使用金鑰"),
    "Your journal is in Piru's encrypted backup on this device. It opens as soon as iCloud Keychain brings the key, or when you enter the key yourself.": (
        "你的日记在这台设备上 Piru 的加密备份里。iCloud 钥匙串送达密钥后，或你自己输入密钥后，即可打开。",
        "你的日記在這部裝置上 Piru 的加密備份裡。iCloud 鑰匙圈送達金鑰後，或你自己輸入金鑰後，即可打開。",
    ),
    "Keep it where you keep passwords. Anyone who has it can open your Piru backups.": (
        "请把它和你的密码存放在一起。任何拿到它的人都能打开你的 Piru 备份。",
        "請把它和你的密碼存放在一起。任何拿到它的人都能開啟你的 Piru 備份。",
    ),
    "The 64 characters another of your devices shows under Show Backup Key. Piru's backups on this device are sealed with it from then on.": (
        "也就是你的另一台设备在“显示备份密钥”中显示的 64 个字符。此后，这台设备上的 Piru 备份将用它加密。",
        "也就是你的另一部裝置在「顯示備份金鑰」中顯示的 64 個字元。此後，這部裝置上的 Piru 備份將用它加密。",
    ),
    "That isn't a Piru backup key. A key is 64 characters: digits and the letters A to F.": (
        "这不是 Piru 备份密钥。密钥由 64 个字符组成：数字和字母 A 到 F。",
        "這不是 Piru 備份金鑰。金鑰由 64 個字元組成：數字和字母 A 到 F。",
    ),
    "That key doesn't open this backup.": (
        "这把密钥打不开这份备份。",
        "這把金鑰打不開這份備份。",
    ),
    "This backup opens with the backup key of the device that made it: the 64 characters that device shows under Show Backup Key.": (
        "这份备份要用制作它的那台设备的备份密钥才能打开：也就是那台设备在“显示备份密钥”中显示的 64 个字符。",
        "這份備份要用製作它的那部裝置的備份金鑰才能打開：也就是那部裝置在「顯示備份金鑰」中顯示的 64 個字元。",
    ),
    "This device doesn't have the key for this backup yet. iCloud Keychain brings it from your other devices, or you can enter it in Privacy ▸ Device Backups.": (
        "这台设备还没有这份备份的密钥。iCloud 钥匙串会从你的其他设备送来，你也可以在“隐私 ▸ 设备备份”中输入。",
        "這部裝置還沒有這份備份的金鑰。iCloud 鑰匙圈會從你的其他裝置送來，你也可以在「隱私 ▸ 裝置備份」中輸入。",
    ),
    "When on, Piru encrypts your journal with your backup passphrase and saves it to your private iCloud Drive each time you leave the app. It's end-to-end encrypted: **neither Apple nor Piru can read it**. It restores on your other devices with the passphrase.": (
        "开启后，每次离开 App 时，Piru 都会用你的备份口令加密日记，并保存到你的私人 iCloud 云盘。备份采用端到端加密：**Apple 和 Piru 都无法读取**。在你的其他设备上，用口令即可恢复。",
        "開啟後，每次離開 App 時，Piru 都會用你的備份通行碼加密日記，並儲存到你的私人 iCloud 雲碟。備份採用端對端加密：**Apple 和 Piru 都無法讀取**。在你的其他裝置上，用通行碼即可還原。",
    ),
    "Everything Piru stores in the app on this device. Backups of this device carry Piru's encrypted backup in place of your journal.": (
        "Piru 在这台设备的 App 中存储的全部内容。这台设备的备份存放的是 Piru 的加密备份，而不是你的日记。",
        "Piru 在這部裝置的 App 中儲存的全部內容。這部裝置的備份存放的是 Piru 的加密備份，而不是你的日記。",
    ),
    "Everything Piru stores in the app on this device. Backups of this device include it.": (
        "Piru 在这台设备的 App 中存储的全部内容。这台设备的备份包含这些内容。",
        "Piru 在這部裝置的 App 中儲存的全部內容。這部裝置的備份包含這些內容。",
    ),
    # Device backups: the key section's notes
    "The key opens Piru's encrypted backups. It travels in iCloud Keychain, and a copy of your own opens them where iCloud Keychain doesn't reach.": (
        "这把密钥可以打开 Piru 的加密备份。它通过 iCloud 钥匙串传递；在 iCloud 钥匙串到不了的地方，你自己保存的那份也能打开备份。",
        "這把金鑰可以打開 Piru 的加密備份。它透過 iCloud 鑰匙圈傳遞；在 iCloud 鑰匙圈到不了的地方，你自己保存的那份也能打開備份。",
    ),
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
    "The new total reads as a full supply on the supply bar.": (
        "新的总量在库存条上显示为满量。",
        "新的總量在庫存條上顯示為滿量。",
    ),
    "The new totals read as a full supply on the supply bar.": (
        "新的总量在库存条上显示为满量。",
        "新的總量在庫存條上顯示為滿量。",
    ),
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
    "Opens Piru on Inventory, Interactions, the Timeline or My Meds.": (
        "打开 Piru 的库存、相互作用、时间轴或我的用药页面。",
        "開啟 Piru 的庫存、相互作用、時間軸或我的用藥頁面。",
    ),
    "Navigation": ("导航", "導覽"),
    "Screen": ("页面", "頁面"),
    "Open ${screen}": ("打开${screen}", "開啟${screen}"),
    "%lld more": ("还有 %lld 项", "還有 %lld 項"),
    "%@ %@ remaining, %lld%% eliminated": (
        "剩余 %1$@ %2$@，已消除 %3$lld%%",
        "剩餘 %1$@ %2$@，已消除 %3$lld%%",
    ),
    "One standard drink": ("按 1 标准杯计", "按 1 標準杯計"),
    "Minutes for each phase. Leave a phase blank to skip it; the timeline will interpolate from what you provide. A blank Total is the sum of the phases.": (
        "每个阶段的分钟数。留空可跳过；时间轴会根据你提供的数据进行插值。总时长留空时为各阶段之和。",
        "每個階段的分鐘數。留空可跳過；時間軸會根據你提供的資料進行插值。總時長留空時為各階段之和。",
    ),
    "Crushed (taken as immediate release)": ("碾碎服用（按速释计）", "磨碎服用（按速釋計）"),
    "%@ · crushed": ("%@ · 碾碎", "%@ · 磨碎"),
    "Search scope": ("搜索范围", "搜尋範圍"),
    "Calibration": ("校准", "校準"),
    "Feeling, energy and dopamine curves based on the entries this model supports.": (
        "根据模型支持的记录估计感受、精力与多巴胺曲线。",
        "根據模型支援的記錄估計感受、精力與多巴胺曲線。",
    ),
    "Modeled dopamine (solid) and the level it adapts to (dashed). Above that level the model reads reward; below it, comedown once the stores run low.": (
        "模型估计的多巴胺（实线）及其逐渐适应的水平（虚线）。高于该水平时，模型将其视为奖赏；低于该水平且储存不足时，视为下头。",
        "模型估計的多巴胺（實線）及其逐漸適應的水準（虛線）。高於該水準時，模型將其視為獎賞；低於該水準且儲存不足時，視為下頭。",
    ),
    "Modeled dopamine (solid) and the level it adapts to (dashed). The gap above that level is what the model reads as reward.": (
        "模型估计的多巴胺（实线）及其逐渐适应的水平（虚线）。高出该水平的部分即模型视为的奖赏。",
        "模型估計的多巴胺（實線）及其逐漸適應的水準（虛線）。高出該水準的部分即模型視為的獎賞。",
    ),
    "Dopamine stores": ("多巴胺储存", "多巴胺儲存"),
    "How full the modeled vesicle stores are. Releasers draw them down; synthesis refills them, slower while dopamine is still high.": (
        "模型中囊泡储存的充盈程度。释放剂会将其消耗；合成会将其补充，多巴胺仍偏高时补充较慢。",
        "模型中囊泡儲存的充盈程度。釋放劑會將其消耗；合成會將其補充，多巴胺仍偏高時補充較慢。",
    ),
    "How full the modeled vesicle stores are. Releasers draw them down; synthesis refills them, slower while dopamine is still high. Low stores weigh on Energy as lethargy.": (
        "模型中囊泡储存的充盈程度。释放剂会将其消耗；合成会将其补充，多巴胺仍偏高时补充较慢。储存偏低时会以倦怠拖低精力。",
        "模型中囊泡儲存的充盈程度。釋放劑會將其消耗；合成會將其補充，多巴胺仍偏高時補充較慢。儲存偏低時會以倦怠拖低精力。",
    ),
    "resting": ("静息", "靜息"),
    "full": ("充满", "充滿"),
    "Peaks about %@ after the first dose": ("约在首剂后 %@ 达到峰值", "約在首劑後 %@ 達到峰值"),
    "Lowest at %@ full, about %@ after the first dose": (
        "最低降至 %1$@，约在首剂后 %2$@",
        "最低降至 %1$@，約在首劑後 %2$@",
    ),
    "Amphetamine-type releasers move dopamine out of its storage vesicles into the cell and push it out through the dopamine transporter, running in reverse.": (
        "苯丙胺类释放剂会把多巴胺从储存囊泡移入细胞质，再经反向运转的多巴胺转运体将其排出细胞。",
        "安非他命類釋放劑會把多巴胺從儲存囊泡移入細胞質，再經反向運轉的多巴胺轉運體將其排出細胞。",
    ),
    "In the model, releasers draw the stores down and reuptake blockers leave them full. Synthesis refills them, slower while dopamine is raised and faster the longer they have been low. A releaser lifts dopamine less as the stores empty, so a repeat dose while they are low lifts it less than the first.": (
        "在模型中，释放剂会消耗储存，再摄取抑制剂则不会。合成会补充储存：多巴胺偏高时较慢，储存偏低越久则越快。储存越空，释放剂对多巴胺的提升越小，因此在储存偏低时追加的剂量提升得比第一剂少。",
        "在模型中，釋放劑會消耗儲存，再攝取抑制劑則不會。合成會補充儲存：多巴胺偏高時較慢，儲存偏低越久則越快。儲存越空，釋放劑對多巴胺的提升越小，因此在儲存偏低時追加的劑量提升得比第一劑少。",
    ),
    "Dopamine adapts toward its recent level. Above that level the model reads reward; below it, once the stores run low, comedown.": (
        "多巴胺会逐渐适应其近期水平。高于该水平时，模型将其视为奖赏；低于该水平且储存不足时，视为下头。",
        "多巴胺會逐漸適應其近期水準。高於該水準時，模型將其視為獎賞；低於該水準且儲存不足時，視為下頭。",
    ),
    "Dopamine adapts toward its recent level. The gap above that level is what the model reads as reward.": (
        "多巴胺会逐渐适应其近期水平。高出该水平的部分即模型视为的奖赏。",
        "多巴胺會逐漸適應其近期水準。高出該水準的部分即模型視為的獎賞。",
    ),
    "1 day ago": ("1 天前", "1 天前"),
    "Discard Note": ("放弃备注", "放棄備註"),
    "Discard Summary": ("放弃总结", "放棄總結"),
    "Add Session Note": ("添加场次备注", "新增場次備註"),
    "Opens Piru on a new note, or the summary, of your most recent session.": (
        "在 Piru 中为你最近的场次打开一条新备注或总结。",
        "在 Piru 中為你最近的場次開啟一則新備註或總結。",
    ),
    "Add ${kind} to the latest session": ("为最近的场次添加${kind}", "為最近的場次新增${kind}"),
    "There is no session to add a note to yet.": (
        "还没有可以添加备注的场次。",
        "還沒有可以新增備註的場次。",
    ),
    "Note Kind": ("备注类型", "備註類型"),
    "Counted from your %@ dose": ("从你 %@ 的剂量起算", "從你 %@ 的劑量起算"),
    "^[%lld combination](inflect: true)": ("%lld 种组合", "%lld 種組合"),
    "Paired both ways. You can send each other sessions.": (
        "已双向配对。你们可以互相发送场次了。",
        "已雙向配對。你們可以互相傳送場次了。",
    ),
    "Unlock to Open Your Journal": ("解锁后打开你的日记", "解鎖後開啟你的日記"),
    "Piru couldn't open your journal file this time, so these counts are of temporary storage. The file is kept on this device, and anything logged now is gone when Piru closes.": (
        "Piru 这次未能打开你的日记文件，所以这里的数字来自临时存储。文件仍保留在这台设备上，现在记录的内容会在 Piru 关闭时消失。",
        "Piru 這次未能開啟你的日記檔案，所以這裡的數字來自暫時儲存空間。檔案仍保留在這部裝置上，現在記錄的內容會在 Piru 關閉時消失。",
    ),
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
    "An example: one dose of amphetamine by mouth, as the model estimates it.": (
        "示例：口服一剂苯丙胺，按模型的估计绘制。",
        "範例：口服一劑安非他命，依模型的估計繪製。",
    ),
    "One dose, as the model draws it. The good feeling peaks around hour %lld, the weight around hour %lld.": (
        "模型绘出的一剂。愉悦感约在第 %lld 小时最强，沉重感约在第 %lld 小时最强。",
        "模型繪出的一劑。愉悅感約在第 %lld 小時最強，沉重感約在第 %lld 小時最強。",
    ),
    "You take a dose. Dopamine goes up and stays up for hours.": (
        "你服下一剂。多巴胺升高，并持续数小时。",
        "你服下一劑。多巴胺升高，並持續數小時。",
    ),
    "Your brain gets used to it.": ("你的大脑会逐渐适应。", "你的大腦會逐漸適應。"),
    "What feels good is the gap between the two.": (
        "让你感觉好的，是两者之间的差距。",
        "讓你感覺好的，是兩者之間的差距。",
    ),
    "So it feels best on the way up. Two hours after the peak, dopamine is down %@ and the good feeling is down %@.": (
        "所以上升阶段感觉最好。峰值过后两小时，多巴胺下降 %@，愉悦感下降 %@。",
        "所以上升階段感覺最好。峰值過後兩小時，多巴胺下降 %@，愉悅感下降 %@。",
    ),
    "The dose also uses up dopamine stores. They take hours to refill.": (
        "这一剂还会消耗多巴胺储存，需要数小时才能补回。",
        "這一劑還會消耗多巴胺儲存，需要數小時才能補回。",
    ),
    "While the stores are low you feel a weight: tense and restless.": (
        "储存偏低时，你会感到一种沉重感：紧绷、坐立不安。",
        "儲存偏低時，你會感到一種沉重感：緊繃、坐立不安。",
    ),
    "Energy comes first. It dips while the stores are low, then outlasts the good feeling.": (
        "精力最先出现。储存偏低时它会回落，之后比愉悦感持续得更久。",
        "精力最先出現。儲存偏低時它會回落，之後比愉悅感持續得更久。",
    ),
    "The same dose again at hour %lld: dopamine goes %@ higher, it feels %@ better than the first time, and the weight is %@× heavier.": (
        "在第 %lld 小时再服同样一剂：多巴胺再高出 %@，感觉比第一次好 %@，沉重感是原来的 %@ 倍。",
        "在第 %lld 小時再服同樣一劑：多巴胺再高出 %@，感覺比第一次好 %@，沉重感是原來的 %@ 倍。",
    ),
    "The same dose again at hour %lld: dopamine goes %@ higher, it feels %@ less good than the first time, and the weight is %@× heavier.": (
        "在第 %lld 小时再服同样一剂：多巴胺再高出 %@，感觉比第一次差 %@，沉重感是原来的 %@ 倍。",
        "在第 %lld 小時再服同樣一劑：多巴胺再高出 %@，感覺比第一次差 %@，沉重感是原來的 %@ 倍。",
    ),
    "The same dose again at hour %lld: dopamine goes %@ higher, it feels no better than the first time, and the weight is %@× heavier.": (
        "在第 %lld 小时再服同样一剂：多巴胺再高出 %@，感觉并不比第一次更好，沉重感是原来的 %@ 倍。",
        "在第 %lld 小時再服同樣一劑：多巴胺再高出 %@，感覺並不比第一次更好，沉重感是原來的 %@ 倍。",
    ),
    "Previous step": ("上一步", "上一步"),
    "Next step": ("下一步", "下一步"),
    "Pause": ("暂停", "暫停"),
    "Play the explanation · %@": ("播放讲解 · %@", "播放講解 · %@"),
    "Replay": ("重播", "重播"),
    "Play": ("播放", "播放"),
    "Step": ("步骤", "步驟"),
    "what your brain is used to": ("大脑已适应的水平", "大腦已適應的水準"),
    "the gap": ("差距", "差距"),
    "weight": ("沉重感", "沉重感"),
    "Assumptions and limits": ("假设与局限", "假設與限制"),
    "Support Piru": ("支持 Piru", "支持 Piru"),
    "Ko-fi, Throne, Monero or Bitcoin": (
        "Ko-fi、Throne、门罗币或比特币",
        "Ko-fi、Throne、門羅幣或比特幣",
    ),
    "Piru is free, with no ads, no account and no subscription. If it's useful to you, you can help keep it going.": (
        "Piru 免费，没有广告、账号或订阅。如果它对你有用，你可以支持它继续开发。",
        "Piru 免費，沒有廣告、帳號或訂閱。如果它對你有用，你可以支持它繼續開發。",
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
    "Piru can also save the same encrypted backup to a folder you pick, in Files or a cloud app like Nextcloud or Dropbox, each time you leave the app. The **Back Up Piru** shortcut makes the same file for an automation.": (
        "Piru 也可以在你每次离开应用时，把同一份加密备份保存到你选择的文件夹，可以在“文件”里，也可以在 Nextcloud、Dropbox 等云应用里。**备份 Piru** 快捷指令会为自动化生成同一个文件。",
        "Piru 也可以在你每次離開 App 時，把同一份加密備份儲存到你選擇的資料夾，可以在「檔案」裡，也可以在 Nextcloud、Dropbox 等雲端 App 裡。**備份 Piru** 捷徑會為自動化產生同一個檔案。",
    ),
    "Saved each time you leave the app, sealed with the same key as your iCloud backup. Turning this off leaves the last backup in the folder.": (
        "每次离开应用时保存，并用与 iCloud 备份相同的密钥加密。关闭后，最后一份备份会留在文件夹里。",
        "每次離開 App 時儲存，並用與 iCloud 備份相同的金鑰加密。關閉後，最後一份備份會留在資料夾裡。",
    ),
    "This Folder Holds a Piru Backup": ("此文件夹已有 Piru 备份", "此資料夾已有 Piru 備份"),
    "Merge It, Then Back Up Here": ("先合并，再备份到这里", "先合併，再備份到這裡"),
    "Replace It": ("替换", "取代"),
    "Backing up here replaces it. Merge it first to keep entries it has and your journal lacks.": (
        "备份到这里会替换它。先合并，可以保留它有而你的日记没有的记录。",
        "備份到這裡會取代它。先合併，可以保留它有而你的日記沒有的紀錄。",
    ),
    "This device's key doesn't open it, and backing up here replaces it. To keep its entries, import it first with Import….": (
        "这台设备的密钥打不开它，备份到这里会替换它。要保留其中的记录，请先用“导入…”导入。",
        "這部裝置的金鑰打不開它，備份到這裡會取代它。要保留其中的紀錄，請先用「匯入…」匯入。",
    ),
    "Back Up Piru": ("备份 Piru", "備份 Piru"),
    "Makes an encrypted backup of your journal, sealed with the same key as your iCloud backup, for the shortcut to save wherever you choose.": (
        "为你的日记生成一份加密备份，用与 iCloud 备份相同的密钥加密，交给快捷指令保存到你选择的地方。",
        "為你的日記產生一份加密備份，用與 iCloud 備份相同的金鑰加密，交給捷徑儲存到你選擇的地方。",
    ),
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
    "Device Backups Carry": ("设备备份包含", "裝置備份包含"),
    "Your Journal": ("你的日记", "你的日記"),
    "Encrypted Backup": ("加密备份", "加密備份"),
    "Nothing": ("无", "無"),
    "Nothing Included": ("不含任何内容", "不含任何內容"),
    "Backups of this device carry your journal as it is.": (
        "这台设备的备份按原样包含你的日记。",
        "這部裝置的備份按原樣包含你的日記。",
    ),
    "Keep Settings": (
        "保留设置",
        "保留設定",
    ),
    "Settings Only": (
        "仅设置",
        "僅設定",
    ),
    "Backups of this device carry only Piru's settings. If you lose this device or erase it, only iCloud Backup or your backup folder can bring your journal back.": (
        "这台设备的备份只包含 Piru 的设置。如果设备丢失或被抹掉，只有 iCloud 备份或你的备份文件夹能找回你的日记。",
        "這部裝置的備份只包含 Piru 的設定。如果裝置遺失或被清除，只有 iCloud 備份或你的備份資料夾能找回你的日記。",
    ),
    "Backups of this device carry only Piru's settings. If you lose this device or erase it, none of your journal will be restored.": (
        "这台设备的备份只包含 Piru 的设置。如果设备丢失或被抹掉，你日记的任何内容都不会恢复。",
        "這部裝置的備份只包含 Piru 的設定。如果裝置遺失或被清除，你日記的任何內容都不會回復。",
    ),
    "Backups of this device carry nothing of Piru. If you lose this device or erase it, only iCloud Backup or your backup folder can bring your journal back.": (
        "这台设备的备份不含 Piru 的任何内容。如果设备丢失或被抹掉，只有 iCloud 备份或你的备份文件夹能找回你的日记。",
        "這部裝置的備份不含 Piru 的任何內容。如果裝置遺失或被清除，只有 iCloud 備份或你的備份資料夾能找回你的日記。",
    ),
    "Backups of this device carry nothing of Piru. If you lose this device or erase it, Piru starts again empty.": (
        "这台设备的备份不含 Piru 的任何内容。如果设备丢失或被抹掉，Piru 会从空白重新开始。",
        "這部裝置的備份不含 Piru 的任何內容。如果裝置遺失或被清除，Piru 會從空白重新開始。",
    ),
    "Everything Piru stores in the app on this device.": (
        "Piru 在这台设备的应用里存储的一切。",
        "Piru 在這部裝置的 App 裡儲存的一切。",
    ),
    "Unavailable": ("不可用", "無法使用"),
    # Effect Engine v2: Sleep Horizon, uncertainty bands, tolerance & updated story
    "Sleep Horizon": ("预计入睡时间", "預計入睡時間"),
    "+%@ later": ("推迟 %@", "推遲 %@"),
    "Near habitual bedtime": ("接近平时就寝时间", "接近平時就寢時間"),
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
    "As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Feeling below baseline before recovering overnight; deeper dips deepen toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.": (
        "当多巴胺降到适应设定点以下时，急性适应与残余清醒度可能将感受拉低至基线以下，随后在夜间恢复；跌落越深，曲线越偏向红色。阴影带表示不同人群代谢与敏感度差异下的典型 80% 区间。",
        "當多巴胺降到適應設定點以下時，急性適應與殘餘清醒度可能將感受拉低至基線以下，隨後在夜間恢復；跌落越深，曲線越偏向紅色。陰影帶表示不同人群代謝與敏感度差異下的典型 80% 區間。",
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
    "One dose, as the model draws it. Feeling peaks around hour %lld, while wakefulness delays sleep by about %@.": (
        "模型绘制的单次剂量过程。感受大约在第 %lld 小时达到峰值，而清醒感会让入睡推迟约 %@。",
        "模型繪製的單次劑量過程。感受大約在第 %lld 小時達到峰值，而清醒感會讓入睡推遲約 %@。",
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
    "So it feels strongest on the way up. 2 hours after the peak, dopamine is down %@ while Feeling is down %@.": (
        "因此在上升阶段感觉最强。峰值后 2 小时，多巴胺下降了 %@，而感受已下降了 %@。",
        "因此在上升階段感覺最強。峰值後 2 小時，多巴胺下降了 %@，而感受已下降了 %@。",
    ),
    "Energy and focus follow a slower clock, declining steadily and outlasting Feeling.": (
        "精力与专注遵循更慢的节律，回落更平缓，也比感受持续更久。",
        "精力與專注遵循更慢的節律，回落更平緩，也比感受持續更久。",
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
    "%@ is in Profiles already.": (
        "“%@”已在“个人资料”中。",
        "「%@」已在「個人檔案」中。",
    ),
    "%@ is in Profiles now. No device was added.": (
        "“%@”现已在“个人资料”中。没有添加任何设备。",
        "「%@」現已在「個人檔案」中。沒有加入任何裝置。",
    ),
    "%@ isn't in Profiles yet. Adding this adds them, so you can share back.": (
        "“%@”还不在“个人资料”中。添加后，你也能向对方共享。",
        "「%@」還不在「個人檔案」中。加入後，你也能分享給對方。",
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
    "%@ is in Sharing already.": (
        "“%@”已在“共享”中。",
        "「%@」已在「共享」中。",
    ),
    "%@ is on a new phone or reinstalled Piru": (
        "“%@”换了新手机或重装了 Piru",
        "「%@」換了新手機或重新安裝了 Piru",
    ),
    "%@ is under Sharing now. No device was added.": (
        "“%@”现已在“共享”中。没有添加任何设备。",
        "「%@」現已在「共享」中。沒有加入任何裝置。",
    ),
    "%@ isn't in Sharing yet. Adding this adds them, so you can share back.": (
        "“%@”还不在“共享”中。添加后，你也能向对方共享。",
        "「%@」還不在「共享」中。加入後，你也能分享給對方。",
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
    "%@ was removed from your devices earlier. On %@, open Settings ▸ Devices & Backup ▸ Your Devices in Piru, open its own page and choose Remove This Device. Then connect it again with a new code.": (
        "“%@”之前已从你的设备中移除。请在“%@”上打开 Piru 的“设置 ▸ 设备与备份 ▸ 你的设备”，进入它自己的页面并选择“移除此设备”，然后用新代码重新连接。",
        "「%@」之前已從你的裝置中移除。請在「%@」上打開 Piru 的「設定 ▸ 裝置與備份 ▸ 你的裝置」，進入它自己的頁面並選擇「移除此裝置」，然後用新代碼重新連線。",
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
    "A person sees your journal only after you share it with them.": (
        "只有在你与某人共享后，对方才能看到你的日记。",
        "只有在你分享給某人後，對方才能看到你的日記。",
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
    "Add someone first: you each scan the other's invite, once.": (
        "请先添加某人：你们各自扫描一次对方的邀请。",
        "請先加入某人：你們各自掃描一次對方的邀請。",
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
    "Added Already": (
        "已添加",
        "已加入",
    ),
    "Added just now": (
        "刚刚添加",
        "剛剛加入",
    ),
    "Adding someone turns on Send & Receive Journal, so what they share can arrive.": (
        "添加某人会开启“收发日记”，这样对方共享的内容才能送达。",
        "加入某人會開啟「收發日記」，這樣對方分享的內容才能送達。",
    ),
    "All substance data ships with the app.": (
        "所有物质资料都随 App 提供。",
        "所有物質資料都隨 App 提供。",
    ),
    "Also Saved Copies and the encrypted backup in iCloud Drive. Encrypted in a Folder turns off, and its last file stays in the folder. Your Watch clears its copy when it reconnects.": (
        "还包括已保存的副本和 iCloud 云盘中的加密备份。“加密存于文件夹”会关闭，最后一个文件留在文件夹中。Watch 会在重新连接后清除其副本。",
        "還包括已儲存的副本和 iCloud 雲碟中的加密備份。「加密存於資料夾」會關閉，最後一個檔案留在資料夾中。Watch 會在重新連線後清除其副本。",
    ),
    "Anyone who can read the backup can read it.": (
        "任何能读取该备份的人都能读取它。",
        "任何能讀取該備份的人都能讀取它。",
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
    "Backups, export & import are under Tools › Devices & Backup; preferences are under Settings.": (
        "备份、导出与导入在“工具 › 设备与备份”；偏好设置在“设置”。",
        "備份、匯出與匯入在「工具 › 裝置與備份」；偏好設定在「設定」。",
    ),
    "Check that %@ shows these three words. It gets your journal and can change it.": (
        "确认“%@”显示的是这三个词。它会获得你的日记，并且可以修改。",
        "確認「%@」顯示的是這三個詞。它會取得你的日記，並且可以修改。",
    ),
    "Checking for saved copies…": (
        "正在查找已保存的副本…",
        "正在尋找已儲存的副本…",
    ),
    "Choose a Photo of Their Invite": (
        "选择对方邀请的照片",
        "選擇對方邀請的照片",
    ),
    "Choose first whether this device's journal merges with the one on your Apple Account.": (
        "请先选择此设备的日记是否与你 Apple 账户上的日记合并。",
        "請先選擇此裝置的日記是否與你 Apple 帳號上的日記合併。",
    ),
    "Choose What %@ Sees": (
        "选择“%@”可见的内容",
        "選擇「%@」可看到的內容",
    ),
    "Choose…": (
        "选择…",
        "選擇…",
    ),
    "Close Piru and open it again to see the journal from before the merge.": (
        "关闭 Piru 再重新打开，即可看到合并前的日记。",
        "關閉 Piru 再重新打開，即可看到合併前的日記。",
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
    "Device backups bring back nothing of Piru.": (
        "设备备份不会恢复任何 Piru 内容。",
        "裝置備份不會還原任何 Piru 內容。",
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
    "One of you scans the other's invite. Nothing is shared until you choose what.": (
        "一方扫描另一方的邀请即可。在你选择共享什么之前，不会共享任何内容。",
        "一方掃描另一方的邀請即可。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "They scan your invite. Nothing is shared until you choose what.": (
        "对方扫描你的邀请。在你选择共享什么之前，不会共享任何内容。",
        "對方掃描你的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "Send your invite, or add theirs. Nothing is shared until you choose what.": (
        "发送你的邀请，或添加对方的邀请。在你选择共享什么之前，不会共享任何内容。",
        "傳送你的邀請，或加入對方的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "%@ opened your invite. Nothing is shared until you choose what.": (
        "%@打开了你的邀请。在你选择共享什么之前，不会共享任何内容。",
        "%@打開了你的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "Opened your invite": ("已打开你的邀请", "已開啟你的邀請"),
    "Each of you adds the other with their invite. Nothing is shared until you choose what.": (
        "你们各自用对方的邀请添加对方。在你选择共享什么之前，不会共享任何内容。",
        "你們各自用對方的邀請加入對方。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "Each of you chooses what the other sees.": (
        "你们各自选择对方能看到什么。",
        "你們各自選擇對方能看到什麼。",
    ),
    "Each profile is a separate journal on this device, and deleting one deletes its journal. People with their own phone are in %@.": (
        "每个个人资料都是此设备上的一本独立日记，删除个人资料会删除其日记。使用自己手机的人在“%@”中。",
        "每個個人檔案都是此裝置上的一本獨立日記，刪除個人檔案會刪除其日記。使用自己手機的人在「%@」中。",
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
    "Getting your journal…": (
        "正在获取你的日记…",
        "正在取得你的日記…",
    ),
    "Go Back to Before the Merge": (
        "回到合并之前",
        "回到合併之前",
    ),
    "Going back moves the entries logged since the merge to Saved Copies.": (
        "回到之前后，合并以来记录的内容会移到已保存的副本中。",
        "回到之前後，合併以來記錄的內容會移到已儲存的副本中。",
    ),
    "Hasn't opened it yet": ("尚未打开", "尚未開啟"),
    "Have Piru on another device?": (
        "在其他设备上也有 Piru？",
        "在其他裝置上也有 Piru？",
    ),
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
    "Is this someone else's device?": (
        "这是别人的设备吗？",
        "這是別人的裝置嗎？",
    ),
    "It gets your journal and can change it.": (
        "它会获得你的日记，并且可以修改。",
        "它會取得你的日記，並且可以修改。",
    ),
    "It goes wherever this device backs up, and can be read there.": (
        "它会随此设备一起备份到任何地方，并可在那里被读取。",
        "它會隨此裝置一起備份到任何地方，並可在那裡被讀取。",
    ),
    "It stops getting changes to your journal. Entries already on it stay there.": (
        "它不再接收你日记的更改。已在其上的记录会保留。",
        "它不再接收你日記的變更。已在其上的記錄會保留。",
    ),
    "It went back to the journal it had before, and this device is no longer one of its devices.": (
        "它已回到之前的日记，此设备也不再属于它的设备。",
        "它已回到之前的日記，此裝置也不再屬於它的裝置。",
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
    "Keeping them separate turns Send & Receive Journal off on this device.": (
        "保持分开会关闭此设备上的“收发日记”。",
        "保持分開會關閉此裝置上的「收發日記」。",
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
    "Makes an encrypted backup of your journal, encrypted with the same key as your iCloud backup, for the shortcut to save wherever you choose.": (
        "为你的日记制作一份加密备份，使用与 iCloud 备份相同的密钥加密，交由快捷指令保存到你选择的任何位置。",
        "為你的日記製作一份加密備份，使用與 iCloud 備份相同的金鑰加密，交由捷徑儲存到你選擇的任何位置。",
    ),
    "Medications, inventory, and shortcuts that are on both will appear twice. Each device keeps a copy from before in Saved Copies.": (
        "两边都有的用药、库存和快捷项会出现两次。每台设备都会在已保存的副本中保留一份之前的副本。",
        "兩邊都有的用藥、庫存和快捷項目會出現兩次。每部裝置都會在已儲存的副本中保留一份之前的副本。",
    ),
    "Merge Both Journals": (
        "合并两本日记",
        "合併兩本日記",
    ),
    "Merge keeps your current entries and adds the backup's. Replace puts your current journal in Saved Copies, then restores only the backup.": (
        "合并会保留你当前的记录并加入备份中的记录。替换会先把你当前的日记放入已保存的副本，然后仅恢复备份内容。",
        "合併會保留你目前的記錄並加入備份中的記錄。取代會先把你目前的日記放入已儲存的副本，然後僅還原備份內容。",
    ),
    "Merge or Keep Separate…": (
        "合并或保持分开…",
        "合併或保持分開…",
    ),
    "Merge Undone": (
        "已撤销合并",
        "已還原合併",
    ),
    "Merged with %@": (
        "已与 %@ 合并",
        "已與 %@ 合併",
    ),
    "Name for the new one": (
        "给新的取个名字",
        "為新的取個名字",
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
    "Nothing is deleted. This device keeps its journal and stops exchanging it with your other devices. To use it with them again, add it back.": (
        "不会删除任何内容。此设备保留自己的日记，并停止与你的其他设备交换。要再次与它们一起使用，请重新添加它。",
        "不會刪除任何內容。此裝置保留自己的日記，並停止與你的其他裝置交換。要再次與它們一起使用，請重新加入它。",
    ),
    "Nothing is deleted. This device keeps its journal, and your other devices are added back with a code.": (
        "不会删除任何内容。此设备保留自己的日记，你的其他设备需用代码重新添加。",
        "不會刪除任何內容。此裝置保留自己的日記，你的其他裝置需用代碼重新加入。",
    ),
    "Nothing is shared until you choose what.": (
        "在你选择共享什么之前，不会共享任何内容。",
        "在你選擇分享什麼之前，不會分享任何內容。",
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
    "On your other device, open Settings ▸ Devices & Backup ▸ Your Devices in Piru and choose Connect with a Code.": (
        "在你的另一台设备上，打开 Piru 的“设置 ▸ 设备与备份 ▸ 你的设备”，然后选择“用代码连接”。",
        "在你的另一部裝置上，打開 Piru 的「設定 ▸ 裝置與備份 ▸ 你的裝置」，然後選擇「用代碼連線」。",
    ),
    "Only for your own devices. The device gets your whole journal and can change it.": (
        "仅限你自己的设备。该设备会获得你的整本日记，并且可以修改。",
        "僅限你自己的裝置。該裝置會取得你的整本日記，並且可以修改。",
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
    "Only your devices and the people you share with can read your journal.": (
        "只有你的设备和你共享的对象才能读取你的日记。",
        "只有你的裝置和你分享的對象才能讀取你的日記。",
    ),
    "Only your passphrase opens it.": ("只有你的口令能打开它。", "只有你的通行碼能開啟它。"),
    "Opens Sharing": (
        "打开“共享”",
        "打開「共享」",
    ),
    "Or type the code": (
        "或输入代码",
        "或輸入代碼",
    ),
    "Paste Their Invite": (
        "粘贴对方的邀请",
        "貼上對方的邀請",
    ),
    "Piru couldn't make your invite: the Keychain is locked or unavailable.": (
        "Piru 无法生成你的邀请：钥匙串已锁定或不可用。",
        "Piru 無法產生你的邀請：鑰匙圈已鎖定或無法使用。",
    ),
    "Piru couldn't start sending and receiving on this device. Unlock it and try again.": (
        "Piru 无法在此设备上开始收发。请解锁后重试。",
        "Piru 無法在此裝置上開始收發。請解鎖後再試一次。",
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
    "Same backup, encrypted.": (
        "同一份备份，已加密。",
        "同一份備份，已加密。",
    ),
    "Saved Copies": (
        "已保存的副本",
        "已儲存的副本",
    ),
    "Saved each time you leave the app, encrypted with your Backup Key. Turning this off leaves the last backup in the folder. The **Back Up Piru** shortcut makes the same file for an automation.": (
        "每次离开 App 时保存，用你的备份密钥加密。关闭后，最后一份备份会留在文件夹中。**备份 Piru** 快捷指令会为自动化生成同一个文件。",
        "每次離開 App 時儲存，用你的備份金鑰加密。關閉後，最後一份備份會留在資料夾中。**備份 Piru** 捷徑會為自動化產生同一個檔案。",
    ),
    "Scan each other's invite. Nothing is shared until you choose what.": (
        "互相扫描对方的邀请。在你选择共享什么之前，不会共享任何内容。",
        "互相掃描對方的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "Scan or Type a Code Instead": (
        "改为扫描或输入代码",
        "改為掃描或輸入代碼",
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
    "Send & Receive Journal": (
        "收发日记",
        "收發日記",
    ),
    "Send & Receive Journal is off or couldn't start on this device.": (
        "此设备上的“收发日记”已关闭或无法启动。",
        "此裝置上的「收發日記」已關閉或無法啟動。",
    ),
    "Send & Receive Journal is off, so what %@ shares can't arrive.": (
        "“收发日记”已关闭，因此“%@”共享的内容无法送达。",
        "「收發日記」已關閉，因此「%@」分享的內容無法送達。",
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
    "Someone here already shows under that name.": (
        "这里已经有人使用这个名称。",
        "這裡已經有人使用這個名稱。",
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
    "The 64 characters another of your devices shows under Show Backup Key. Piru's backups on this device are encrypted with it from then on.": (
        "也就是你的另一台设备在“显示备份密钥”中显示的 64 个字符。此后，这台设备上的 Piru 备份将用它加密。",
        "也就是你的另一部裝置在「顯示備份金鑰」中顯示的 64 個字元。此後，這部裝置上的 Piru 備份將用它加密。",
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
    "The journal on your Apple Account": (
        "你 Apple 账户上的日记",
        "你 Apple 帳號上的日記",
    ),
    "The Words Don't Match": (
        "这三个词不一致",
        "這三個詞不一致",
    ),
    "Theirs": (
        "对方的",
        "對方的",
    ),
    "They scan your invite. Add theirs under Apart. Nothing is shared until you choose what.": (
        "对方扫描你的邀请。在“不在身边”下添加对方的邀请。在你选择共享什么之前，不会共享任何内容。",
        "對方掃描你的邀請。在「不在身邊」下加入對方的邀請。在你選擇分享什麼之前，不會分享任何內容。",
    ),
    "This device can't read its list of devices, so nothing is sent or received.": (
        "此设备无法读取它的设备列表，因此不会发送或接收任何内容。",
        "此裝置無法讀取它的裝置列表，因此不會傳送或接收任何內容。",
    ),
    "This device doesn't have the key for this backup yet. iCloud Keychain brings it from your other devices, or you can enter it in Settings ▸ Devices & Backup ▸ Backup ▸ Backup Key.": (
        "这台设备还没有这份备份的密钥。iCloud 钥匙串会从你的其他设备送来，你也可以在“设置 ▸ 设备与备份 ▸ 备份 ▸ 备份密钥”中输入。",
        "這部裝置還沒有這份備份的金鑰。iCloud 鑰匙圈會從你的其他裝置送來，你也可以在「設定 ▸ 裝置與備份 ▸ 備份 ▸ 備份金鑰」中輸入。",
    ),
    "This device goes back to the journal it had before the merge, and leaves your other devices. Entries logged since then go to Saved Copies.": (
        "此设备将回到合并前的日记，并离开你的其他设备。此后记录的内容会移到已保存的副本中。",
        "此裝置將回到合併前的日記，並離開你的其他裝置。此後記錄的內容會移到已儲存的副本中。",
    ),
    "This device has entries of its own, so nothing is sent until you choose.": (
        "此设备有自己的记录，因此在你选择之前不会发送任何内容。",
        "此裝置有自己的記錄，因此在你選擇之前不會傳送任何內容。",
    ),
    "This device is no longer one of your devices. Connect it again in Your Devices.": (
        "此设备已不再是你的设备之一。请在“你的设备”中重新连接。",
        "此裝置已不再是你的裝置之一。請在「你的裝置」中重新連線。",
    ),
    "This device is signed in to the same Apple Account.": (
        "此设备登录的是同一个 Apple 账户。",
        "此裝置登入的是同一個 Apple 帳號。",
    ),
    "This device stops exchanging journals with %@. Nothing is deleted. Turn it back on anytime to catch up.": (
        "此设备将停止与“%@”交换日记。不会删除任何内容。随时重新开启即可跟上最新内容。",
        "此裝置將停止與「%@」交換日記。不會刪除任何內容。隨時重新開啟即可趕上最新內容。",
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
    "This is a different phone. Give the new one a name you can tell apart.": (
        "这是另一部手机。请给新手机起一个你能区分的名字。",
        "這是另一支手機。請給新手機取一個你能分辨的名字。",
    ),
    "This is an encrypted Piru backup. Import it from Tools → Devices & Backup, which asks for its passphrase.": (
        "这是加密的 Piru 备份。请在“工具 → 设备与备份”中导入，届时会要求输入其密码短语。",
        "這是加密的 Piru 備份。請在「工具 → 裝置與備份」中匯入，屆時會要求輸入其密碼短語。",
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
    "This picture has no Piru invite in it.": (
        "这张图片中没有 Piru 邀请。",
        "這張圖片中沒有 Piru 邀請。",
    ),
    "This replaces your current data with the %@ in this copy. Your current journal goes to Saved Copies first. Restart Piru afterwards to load it.": (
        "这将用此副本中的 %@ 替换你当前的数据。你当前的日记会先放入已保存的副本。之后请重新启动 Piru 以加载。",
        "這會用此副本中的 %@ 取代你目前的資料。你目前的日記會先放入已儲存的副本。之後請重新啟動 Piru 以載入。",
    ),
    "To add an iPhone, iPad, or Mac, open Piru on it. It finds this journal through your Apple Account.": (
        "要添加 iPhone、iPad 或 Mac，请在其上打开 Piru。它会通过你的 Apple 账户找到这本日记。",
        "要加入 iPhone、iPad 或 Mac，請在其上開啟 Piru。它會透過你的 Apple 帳號找到這本日記。",
    ),
    "To add another device, use Connect with a Code.": (
        "要添加其他设备，请使用“用代码连接”。",
        "要加入其他裝置，請使用「用代碼連線」。",
    ),
    "To go back here too, first remove %@ from your devices.": (
        "要让这里也回到之前，请先从你的设备中移除 %@。",
        "要讓這裡也回到之前，請先從你的裝置中移除 %@。",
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
    "Turn off Send & Receive Journal?": (
        "要关闭“收发日记”吗？",
        "要關閉「收發日記」嗎？",
    ),
    "Turn On Send & Receive Journal": (
        "开启“收发日记”",
        "開啟「收發日記」",
    ),
    "Turns Send & Receive Journal off. This device keeps only the file's entries, and your current journal goes to Saved Copies first. Your other devices keep theirs, and turning it back on brings their entries back.": (
        "这会关闭“收发日记”。此设备只保留文件中的记录，你当前的日记会先放入已保存的副本。你的其他设备会保留它们的日记，重新开启后，它们的记录会回来。",
        "這會關閉「收發日記」。此裝置只保留檔案中的記錄，你目前的日記會先放入已儲存的副本。你的其他裝置會保留它們的日記，重新開啟後，它們的記錄會回來。",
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
    "Your journal is also on %@": (
        "你的日记也在 %@ 上",
        "你的日記也在 %@ 上",
    ),
    "Your journal is also on your other devices": (
        "你的日记也在你的其他设备上",
        "你的日記也在你的其他裝置上",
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
    "Your journal is shared with as many people as it can be.": (
        "你的日记已与尽可能多的人共享。",
        "你的日記已分享給盡可能多的人。",
    ),
    "Your journal stays the same on this device and your ^[%lld other device](inflect: true).": (
        "你的日记在此设备和你的另外 %lld 台设备上保持不变。",
        "你的日記在此裝置和你的另外 %lld 部裝置上保持不變。",
    ),
    "Your journal, profiles, medications, inventory, and quick-log shortcuts": (
        "你的日记、个人资料、用药、库存和快捷记录快捷项",
        "你的日記、個人檔案、用藥、庫存和快捷記錄快捷項目",
    ),
    "Your other devices' entries are coming over. To undo, open Your Devices.": (
        "你其他设备上的记录正在传过来。如需撤销，请打开“你的设备”。",
        "你其他裝置上的記錄正在傳過來。如要還原，請打開「你的裝置」。",
    ),
    "Your preferences, without the journal.": (
        "你的偏好设置，不含日记。",
        "你的偏好設定，不含日記。",
    ),
    # Sharing: reminders to check on the people in a shared session
    "Check on Friends": ("确认朋友状态", "確認朋友狀態"),
    "In a shared session, a reminder to see how each person is doing, at the turning points of what they logged. Check-ins and quiet hours apply.": (
        "在共享场次中，在每个人所记录内容的转折点提醒你看看对方的状态。“状态确认提醒”和“勿扰时段”同样适用。",
        "在共享場次中，在每個人所記錄內容的轉折點提醒你看看對方的狀態。「狀態確認提醒」和「勿擾時段」同樣適用。",
    ),
    "Check on %@": ("确认%@的状态", "確認%@的狀態"),
    "You are in a session together. A moment to see how they are doing.": (
        "你们正在同一个场次中。花一点时间看看他们的状态。",
        "你們正在同一個場次中。花一點時間看看他們的狀態。",
    ),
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
    "Sharing with %@ ends by itself on %@. This device ends it, the next time Piru is open after that.": (
        "与“%@”的共享将于 %@ 自行结束。届时由本设备在下次打开 Piru 时结束共享。",
        "與「%@」的共享將於 %@ 自行結束。屆時由本裝置在下次打開 Piru 時結束共享。",
    ),
    "Someone added for a set time leaves this session by itself when the time is up.": (
        "限时加入的成员会在时间到后自行离开此场次。",
        "限時加入的成員會在時間到後自行離開此場次。",
    ),
    # Sharing: who a session is with, from the log sheet
    "With": ("和", "和"),
    "Who's With You": ("谁和你在一起", "誰和你在一起"),
    "Ask About Sessions Together": ("询问是否一起的场次", "詢問是否一起的場次"),
    "When someone logged around the same time as your current session, and nearby if you both logged a place, the Journal asks whether you were together.": (
        "有人在你当前场次的同一时间前后记录，且你们都记录了地点时地点相近，日记就会问你们是否在一起。",
        "有人在你目前場次的同一時間前後記錄，且你們都記錄了地點時地點相近，日記就會問你們是否在一起。",
    ),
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
    "What they logged around this time shows on the session's graph. Someone added for a set time leaves this session by itself when the time is up.": (
        "对方在这段时间前后记录的内容会显示在此场次的图表上。限时加入的成员会在时间到后自行离开此场次。",
        "對方在這段時間前後記錄的內容會顯示在此場次的圖表上。限時加入的成員會在時間到後自行離開此場次。",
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
    "To change the server, turn off Send & Receive Journal first. Your entries stay.": (
        "要更换服务器，请先关闭“收发日记”。你的记录会保留。",
        "要更換伺服器，請先關閉「收發日記」。你的記錄會保留。",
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
    "%@ answered, but keeps no files over WebDAV at this address.": (
        "%@ 有响应，但在此地址不提供 WebDAV 文件存储。",
        "%@ 有回應，但在此位址不提供 WebDAV 檔案儲存。",
    ),
    "Backing up here replaces it. Merge it first to keep entries it has and your journal lacks. If another device backs up here, give this one its own folder or user.": (
        "备份到这里会替换它。先合并，可以保留它有而你的日记没有的记录。如果另一台设备也备份到这里，请给这台设备单独的文件夹或用户。",
        "備份到這裡會取代它。先合併，可以保留它有而你的日記沒有的紀錄。如果另一部裝置也備份到這裡，請給這部裝置單獨的資料夾或使用者。",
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
    "Piru connects to a backup server over https only.": (
        "Piru 仅通过 https 连接备份服务器。",
        "Piru 僅透過 https 連線備份伺服器。",
    ),
    "Restore from Your Server…": ("从你的服务器恢复…", "從你的伺服器還原…"),
    "Saved each time you leave the app, encrypted on this device first. Turning this off leaves the last backup on the server.": (
        "每次你离开应用时保存，并先在此设备上加密。关闭后，最后一份备份会留在服务器上。",
        "每次你離開應用程式時儲存，並先在此裝置上加密。關閉後，最後一份備份會留在伺服器上。",
    ),
    "The server didn't accept the user name or password.": (
        "服务器未接受该用户名或密码。",
        "伺服器未接受該使用者名稱或密碼。",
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
    "User Name": ("用户名", "使用者名稱"),
    "Any WebDAV server works: Nextcloud, a NAS, or [piru-backup](https://github.com/kageroumado/piru-backup), which you can run yourself. Your journal is encrypted before it leaves this device, and the server can't read it.": (
        "任何 WebDAV 服务器都可以：Nextcloud、NAS，或你可以自己运行的 [piru-backup](https://github.com/kageroumado/piru-backup)。日记在离开此设备前就已加密，服务器无法读取。",
        "任何 WebDAV 伺服器都可以：Nextcloud、NAS，或你可以自己執行的 [piru-backup](https://github.com/kageroumado/piru-backup)。日記在離開此裝置前就已加密，伺服器無法讀取。",
    ),
    "Nothing answered at %@. Check the address and that the server is running.": (
        "%@ 没有响应。请检查地址，并确认服务器正在运行。",
        "%@ 沒有回應。請檢查位址，並確認伺服器正在執行。",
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
    "This device leaves the journal it shares with your other devices. Its entries stay. To connect it again, choose the same server on them and use a code.": (
        "此设备将离开它与你其他设备共用的日记。它的记录会保留。要重新连接它，请在其他设备上选择同一台服务器，然后使用代码。",
        "此裝置將離開它與你其他裝置共用的日記。它的記錄會保留。要重新連線，請在其他裝置上選擇同一台伺服器，然後使用代碼。",
    ),
    # Usage: sections, their groups and Edit Sections
    "Avg.": ("平均", "平均"),
    "Longest break %@": ("最长间断 %@", "最長間斷 %@"),
    "Apple Health, last %@": ("Apple 健康，最近 %@", "Apple 健康，最近 %@"),
    "How long the breaks between uses run": (
        "各次使用之间的间断有多长",
        "各次使用之間的間斷有多長",
    ),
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
    "Which days and hours held entries": ("哪些日期和时段有条目", "哪些日期和時段有條目"),
    "Which hours of which weekdays": ("星期几的哪些时段", "星期幾的哪些時段"),
    "The hours each substance is logged at": ("各物质的记录时段", "各物質的記錄時段"),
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
    "Where doses sit on each substance's ladder": (
        "各次剂量在各物质剂量阶梯上的位置",
        "各次劑量在各物質劑量階梯上的位置",
    ),
    "The amounts actually taken": ("实际摄入的量", "實際攝入的量"),
    "How many doses in a day, and the wait between": (
        "一天几次剂量，以及两次之间的间隔",
        "一天幾次劑量，以及兩次之間的間隔",
    ),
    "The most-logged substances and their routes": (
        "记录最多的物质及其给药途径",
        "記錄最多的物質及其給藥途徑",
    ),
    "Which substances share a day": ("哪些物质出现在同一天", "哪些物質出現在同一天"),
    "Which of a pair is taken first": ("两种物质中哪种先用", "兩種物質中哪種先用"),
    "How many substances share a day": ("同一天有几种物质", "同一天有幾種物質"),
    "How long sessions run": ("场次持续多久", "場次持續多久"),
    "Check-in mood and energy by hours in": (
        "状态确认中的心情与精力，按场次进行时长",
        "狀態確認中的心情與精力，按場次進行時長",
    ),
    "How heart rate moves after a dose": ("用药后心率的变化", "用藥後心率的變化"),
    "The tags doses carry": ("剂量所带的标签", "劑量所帶的標籤"),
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
    "Every section the journal can fill": ("日记能填满的所有板块", "日記能填滿的所有區塊"),
    "Timing, days in a row, breaks, amounts and food": (
        "时间、连续天数、间隔、用量和饮食",
        "時間、連續天數、間隔、用量和飲食",
    ),
    "Combinations, order, length, mood and heart rate": (
        "组合、先后顺序、时长、心情和心率",
        "組合、先後順序、時長、心情和心率",
    ),
    "relativeAmount.form": ("%2$@ · %1$@", "%2$@ · %1$@"),
    "2 Hours Ago": ("2 小时前", "2 小時前"),
    "An Hour Ago": ("1 小时前", "1 小時前"),
    "Just Now": ("刚刚", "剛剛"),
    "Another Time": ("其他时间", "其他時間"),
    "A Cup": ("一杯", "一杯"),
    "A Drink": ("一杯酒", "一杯酒"),
    "A Piru Backup": ("Piru 备份", "Piru 備份"),
    "A little": ("一点点", "一點點"),
    "A bit less": ("少一些", "少一些"),
    "Usual": ("和平时一样", "和平時一樣"),
    "A bit more": ("多一些", "多一些"),
    "A lot": ("很多", "很多"),
    "A day, cigarette by cigarette": ("一天里的每一支烟", "一天裡的每一支菸"),
    "A day, cup by cup": ("一天里的每一杯", "一天裡的每一杯"),
    "A day, in two entries": ("用两条记录写下一天", "用兩筆記錄寫下一天"),
    "An evening": ("一个晚上", "一個晚上"),
    "An evening, glass by glass": ("一个晚上的每一杯", "一個晚上的每一杯"),
    "A morning, one tap each": ("早晨，每项点一下", "早晨，每項點一下"),
    "A reminder, if you want one": ("需要的话，可以设提醒", "需要的話，可以設提醒"),
    "About %@ %@": ("约 %@ %@", "約 %@ %@"),
    "of caffeine": ("咖啡因", "咖啡因"),
    "of alcohol": ("酒精", "酒精"),
    "Add Another": ("再添加一项", "再新增一項"),
    "Add “%@”": ("添加“%@”", "新增「%@」"),
    "All Here": ("都在这里了", "都在這裡了"),
    "Another File": ("其他文件", "其他檔案"),
    "Choose Another File": ("选择其他文件", "選擇其他檔案"),
    "Choose the File": ("选择文件", "選擇檔案"),
    "Come back and choose the file": ("回到这里，选择该文件", "回到這裡，選擇該檔案"),
    "Importing…": ("正在导入…", "正在匯入…"),
    "No entries in that file": ("该文件中没有记录", "該檔案中沒有記錄"),
    "Black Tea": ("红茶", "紅茶"),
    "Green Tea": ("绿茶", "綠茶"),
    "Espresso": ("浓缩咖啡", "濃縮咖啡"),
    "Latte": ("拿铁", "拿鐵"),
    "Drip Coffee": ("滴滤咖啡", "濾滴咖啡"),
    "Spirit": ("烈酒", "烈酒"),
    "Single": ("单份", "單份"),
    "Double": ("双份", "雙份"),
    "Size": ("杯量", "杯量"),
    "Coffee & Tea": ("咖啡和茶", "咖啡和茶"),
    "Medication": ("药物", "藥物"),
    "Hormones": ("激素", "荷爾蒙"),
    "Everything Else": ("其他一切", "其他一切"),
    "Something Else": ("其他", "其他"),
    "Cigarette": ("香烟", "香菸"),
    "Cigarettes": ("香烟", "香菸"),
    "Vape": ("电子烟", "電子菸"),
    "Joint": ("大麻卷烟", "大麻捲菸"),
    "Bowl or Bong": ("烟斗或水烟壶", "菸斗或水菸壺"),
    "Hookah": ("水烟", "水菸"),
    "Log a Cigarette": ("记录香烟", "記錄香菸"),
    "Log a Vape": ("记录电子烟", "記錄電子菸"),
    "Log a Joint": ("记录大麻卷烟", "記錄大麻捲菸"),
    "Log a Bowl": ("记录一斗", "記錄一斗"),
    "Log a Hookah": ("记录水烟", "記錄水菸"),
    "Log a Cup": ("记录一杯", "記錄一杯"),
    "Log a Drink": ("记录一杯酒", "記錄一杯酒"),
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
    "From DrugsPRO": ("来自 DrugsPRO", "來自 DrugsPRO"),
    "From PsyLog": ("来自 PsyLog", "來自 PsyLog"),
    "From PsychonautWiki Journal": ("来自 PsychonautWiki Journal", "來自 PsychonautWiki Journal"),
    "From Your Other Device": ("来自你的另一台设备", "來自你的另一台裝置"),
    "From a File": ("来自文件", "來自檔案"),
    "From a Piru Backup": ("来自 Piru 备份", "來自 Piru 備份"),
    "Every few days": ("每隔几天", "每隔幾天"),
    "When needed": ("需要时", "需要時"),
    "How Often": ("频率", "頻率"),
    "Taken At": ("服用时间", "服用時間"),
    "Remove Time": ("移除时间", "移除時間"),
    "Example": ("示例", "範例"),
    "Example data. Not medical advice.": (
        "示例数据，不构成医疗建议。",
        "範例資料，不構成醫療建議。",
    ),
    "Export your journal and save the file": ("导出你的日记并保存文件", "匯出你的日記並儲存檔案"),
    "Export your journal in DrugsPRO": ("在 DrugsPRO 中导出你的日记", "在 DrugsPRO 中匯出你的日記"),
    "Save the file": ("保存文件", "儲存檔案"),
    "In Piru, open Settings, then Devices & Backup": (
        "在 Piru 中打开“设置”，然后进入“设备与备份”",
        "在 Piru 中開啟「設定」，然後進入「裝置與備份」",
    ),
    "Open Settings in PsyLog": ("打开 PsyLog 的设置", "開啟 PsyLog 的設定"),
    "Open the Journal app, then Settings": (
        "打开 Journal 应用，然后进入设置",
        "開啟 Journal App，然後進入設定",
    ),
    "Tap Export Data, then Save": (
        "轻点 Export Data，然后点 Save",
        "點一下 Export Data，然後點 Save",
    ),
    "Piru reads JSON from the apps in this list": (
        "Piru 可读取列表中各应用的 JSON 文件",
        "Piru 可讀取清單中各 App 的 JSON 檔案",
    ),
    "It also reads a spreadsheet saved as CSV": (
        "也可读取存为 CSV 的电子表格",
        "也可讀取存為 CSV 的試算表",
    ),
    "Find a substance": ("查找物质", "尋找物質"),
    "Free. No account. Local storage.": (
        "免费。无需账号。本地存储。",
        "免費。無需帳號。本機儲存。",
    ),
    "Hide Names in Reminders": ("在提醒中隐藏名称", "在提醒中隱藏名稱"),
    "Hide Substance Name": ("隐藏物质名称", "隱藏物質名稱"),
    "Import My Journal": ("导入我的日记", "匯入我的日記"),
    "Just Look Around": ("先随便看看", "先隨便看看"),
    "Open My Journal": ("打开我的日记", "開啟我的日記"),
    "Kept as you wrote them": ("按你写的原样保留", "依你寫的原樣保留"),
    "Name on the box": ("药盒上的名称", "藥盒上的名稱"),
    "No Reminder": ("不设提醒", "不設提醒"),
    "Notifications are off for Piru. You can turn them on in Settings.": (
        "Piru 的通知已关闭。你可以在“设置”中打开。",
        "Piru 的通知已關閉。你可以在「設定」中開啟。",
    ),
    "Open Piru on your other device": (
        "在你的另一台设备上打开 Piru",
        "在你的另一部裝置上開啟 Piru",
    ),
    "Settings, Devices & Backup, Your Devices shows a code there.": (
        "在那台设备上，“设置”>“设备与备份”>“你的设备”会显示一个代码。",
        "在那台裝置上，「設定」>「裝置與備份」>「你的裝置」會顯示一組代碼。",
    ),
    "Remind Me %lld Times a Day": ("每天提醒我 %lld 次", "每天提醒我 %lld 次"),
    "Remind Me Once": ("提醒我一次", "提醒我一次"),
    "Remind Me at %@": ("%@ 提醒我", "%@ 提醒我"),
    "Remind Me at %@ and %@": ("%@ 和 %@ 提醒我", "%@ 和 %@ 提醒我"),
    "Remind Me on Dose Days": ("在用药日提醒我", "在用藥日提醒我"),
    "Route: %@": ("给药途径：%@", "給藥途徑：%@"),
    "Switches between logged routes for this substance": (
        "在该物质已记录过的给药途径之间切换",
        "在該物質已記錄過的給藥途徑之間切換",
    ),
    "Scan the Box": ("扫描药盒", "掃描藥盒"),
    "Set Up %@": ("设置 %@", "設定 %@"),
    "Set for tomorrow, once": ("已设为明天提醒一次", "已設為明天提醒一次"),
    "Show tray": ("显示暂存", "顯示暫存"),
    "Measure by volume…": ("按体积计量…", "按體積計量…"),
    "Since %@": ("自 %@ 起", "自 %@ 起"),
    "Still need to log it?": ("还需要记录吗？", "還需要記錄嗎？"),
    "Time for your dose": ("到用药时间了", "到用藥時間了"),
    "The only notification Piru sends is the one you set.": (
        "Piru 只会发送你自己设置的通知。",
        "Piru 只會傳送你自己設定的通知。",
    ),
    "Weight": ("按重量", "按重量"),
    "What do you usually log?": ("你平时会记录什么？", "你平時會記錄什麼？"),
    "Where is your journal?": ("你的日记在哪里？", "你的日記在哪裡？"),
    "Which medication?": ("哪种药物？", "哪種藥物？"),
    "Which of these?": ("是哪一种？", "是哪一種？"),
    "Which one?": ("哪一种？", "哪一種？"),
    "Which strength?": ("哪种规格？", "哪種規格？"),
    "Which supplement?": ("哪种补充剂？", "哪種補充劑？"),
    "Yesterday, in one picture": ("昨天，一图看全", "昨天，一圖看全"),
    "Your Piru backup is in iCloud": ("你的 Piru 备份在 iCloud 中", "你的 Piru 備份在 iCloud 中"),
    "^[%lld name](inflect: true) Piru doesn't know": (
        "Piru 不认识的名称：%lld 个",
        "Piru 不認識的名稱：%lld 個",
    ),
    "^[%lld note](inflect: true)": ("%lld 条备注", "%lld 則備註"),
    "Log an Entry": ("添加记录", "新增記錄"),
    "Log %lld Entries": ("添加 %lld 条记录", "新增 %lld 筆記錄"),
    "Log for %@": ("为%@添加记录", "為%@新增記錄"),
    "Log %lld Entries for %@": ("为%2$@添加 %1$lld 条记录", "為%2$@新增 %1$lld 筆記錄"),
    "Choose a Strength": ("选择规格", "選擇規格"),
    "Enter the Amount": ("输入用量", "輸入用量"),
    "Log 1 entry": ("添加 1 条记录", "新增 1 筆記錄"),
    "Log 1 drink": ("记录 1 杯", "記錄 1 杯"),
    "Search or scan a box": ("搜索或扫描药盒", "搜尋或掃描藥盒"),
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
    "Hats, ribbons, wings and tails for Piru": (
        "给 Piru 的帽子、丝带、翅膀和尾巴",
        "給 Piru 的帽子、絲帶、翅膀和尾巴",
    ),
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
    "Looks": ("造型", "造型"),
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
    "Piru’s Wardrobe": ("Piru 的衣橱", "Piru 的衣櫥"),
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
    "Take Everything Off": ("全部脱下", "全部脫下"),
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
    "A few pages in the Diary, and your days show up here side by side.": (
        "在日记里写上几页，你的日子就会并排出现在这里。",
        "在日記裡寫上幾頁，你的日子就會並排出現在這裡。",
    ),
    "A page a day, and a wardrobe for Piru": (
        "每天一页，还有 Piru 的衣橱",
        "每天一頁，還有 Piru 的衣櫥",
    ),
    "A picture of Piru": ("Piru 的图片", "Piru 的圖片"),
    "A quiet timer, and company": ("安静的计时器，还有陪伴", "安靜的計時器，還有陪伴"),
    "About the same": ("差不多", "差不多"),
    "Add a Past Appointment": ("添加过去的就诊", "加入過去的就診"),
    "Add Appointment": ("添加就诊", "加入就診"),
    "Answer": ("回答", "回答"),
    "Answers": ("回答", "回答"),
    "Answers before: %lld": ("之前的回答：%lld", "之前的回答：%lld"),
    "Answers now: %lld": ("现在的回答：%lld", "現在的回答：%lld"),
    "Anything to remember?": ("有什么想记下的吗？", "有什麼想記下的嗎？"),
    "App Icon": ("App 图标", "App 圖示"),
    "Appetite": ("食欲", "食慾"),
    "Background": ("背景", "背景"),
    "Before": ("之前", "之前"),
    "Changes in Your Routine": ("用药安排的变化", "用藥安排的變化"),
    "Club": ("Club", "Club"),
    "Club isn’t open yet. Until it is, everything in it is yours to use.": (
        "Club 尚未开放。在那之前，里面的一切你都可以使用。",
        "Club 尚未開放。在那之前，裡面的一切你都可以使用。",
    ),
    "Compare weeks, months, or everything since your last appointment, and take one page of it with you.": (
        "比较几周、几个月，或上次就诊以来的一切，并带上一页去就诊。",
        "比較幾週、幾個月，或上次就診以來的一切，並帶上一頁去就診。",
    ),
    "Compare with the week before": ("与前一周比较", "與前一週比較"),
    "Compare your weeks": ("比较你的每一周", "比較你的每一週"),
    "Couldn’t Change the Icon": ("无法更改图标", "無法更改圖示"),
    "Delete Appointment": ("删除就诊", "刪除就診"),
    "Diary": ("手账", "手帳"),
    "Dress Piru": ("给 Piru 换装", "給 Piru 換裝"),
    "Empty": ("空白", "空白"),
    "Every piece on the Diary’s track, every color, and outfits you can save.": (
        "日记进度中的每件单品、每种颜色，以及可保存的造型。",
        "日記進度中的每件單品、每種顏色，以及可儲存的造型。",
    ),
    "Everything in the wardrobe is yours.": (
        "衣橱里的一切都是你的了。",
        "衣櫥裡的一切都是你的了。",
    ),
    "Focus": ("专注", "專注"),
    "Focus with Piru": ("和 Piru 一起专注", "和 Piru 一起專注"),
    "Getting Started": ("开始做事", "開始做事"),
    "Good morning. How is it going?": ("早上好。感觉怎么样？", "早安。感覺怎麼樣？"),
    "Higher than before": ("比之前高", "比之前高"),
    "Honey": ("蜂蜜黄", "蜂蜜黃"),
    "How is the day going?": ("今天过得怎么样？", "今天過得怎麼樣？"),
    "How the days were, from 1 to 5": ("每天的情况，从 1 到 5", "每天的情況，從 1 到 5"),
    "How was today?": ("今天过得怎么样？", "今天過得怎麼樣？"),
    "I kept that day for you.": ("那一天我替你留着了。", "那一天我替你留著了。"),
    "I would like to ask": ("我想问", "我想問"),
    "Keep the questions that come up until then in one place.": (
        "把在那之前想到的问题都记在一处。",
        "把在那之前想到的問題都記在一處。",
    ),
    "Last Appointment": ("上次就诊", "上次就診"),
    "Logging, curves, interactions, reminders, sync, backups and every safety feature are free, and stay free. What you earn in the Diary is yours to keep, with or without Club.": (
        "记录、曲线、相互作用、提醒、同步、备份和所有安全功能都是免费的，并将一直免费。无论有没有 Club，你在日记中获得的都永远属于你。",
        "記錄、曲線、交互作用、提醒、同步、備份和所有安全功能都是免費的，並將一直免費。無論有沒有 Club，你在日記中獲得的都永遠屬於你。",
    ),
    "Lower than before": ("比之前低", "比之前低"),
    "Middle": ("中间值", "中間值"),
    "Middle %@, about the same": ("中间值 %@，差不多", "中間值 %@，差不多"),
    "Middle %@, answers: %lld": ("中间值 %@，回答数：%lld", "中間值 %@，回答數：%lld"),
    "Middle %@, higher than before": ("中间值 %@，比之前高", "中間值 %@，比之前高"),
    "Middle %@, lower than before": ("中间值 %@，比之前低", "中間值 %@，比之前低"),
    "Names of Meds": ("药物名称", "藥物名稱"),
    "Next Appointment": ("下次就诊", "下次就診"),
    "No answers": ("没有回答", "沒有回答"),
    "No goal": ("不设目标", "不設目標"),
    "Nothing written yet": ("还没有写下什么", "還沒有寫下什麼"),
    "One Page to Bring": ("带去就诊的一页", "帶去就診的一頁"),
    "Only Piru is in the picture. Nothing from your journal is.": (
        "图片里只有 Piru，没有你日志中的任何内容。",
        "圖片裡只有 Piru，沒有你日誌中的任何內容。",
    ),
    "Original": ("原版", "原版"),
    "Outfit %lld": ("造型 %lld", "造型 %lld"),
    "Piru closed the book. Stretch a little.": (
        "Piru 合上了书。伸展一下吧。",
        "Piru 合上了書。伸展一下吧。",
    ),
    "Places and icons": ("场景与图标", "場景與圖示"),
    "Plain": ("纯色", "純色"),
    "Poor": ("差", "差"),
    "Questions": ("问题", "問題"),
    "Questions, and one page to bring": ("问题，以及带去的一页", "問題，以及帶去的一頁"),
    "Rain, stars, a garden and a library behind Piru, and Piru on your Home Screen.": (
        "Piru 身后的雨夜、星空、花园和书房，以及主屏幕上的 Piru。",
        "Piru 身後的雨夜、星空、花園和書房，以及主畫面上的 Piru。",
    ),
    "Rainy Night": ("雨夜", "雨夜"),
    "Reading Room": ("书房", "書房"),
    "Renews until you cancel it in the App Store.": (
        "会自动续订，直到你在 App Store 中取消。",
        "會自動續訂，直到你在 App Store 中取消。",
    ),
    "Routine": ("用药安排", "用藥安排"),
    "Save This Outfit": ("保存这套造型", "儲存這套造型"),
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
    "That was good company.": ("有你陪伴真好。", "有你陪伴真好。"),
    "That’s how it went": ("就是这样过的", "就是這樣過的"),
    "The whole wardrobe": ("整个衣橱", "整個衣櫥"),
    "These are your own answers, counted. A difference between two weeks doesn’t say what caused it.": (
        "这些只是对你自己回答的统计。两周之间的差异并不能说明原因。",
        "這些只是對你自己回答的統計。兩週之間的差異並不能說明原因。",
    ),
    "This Week": ("本周", "本週"),
    "Time’s up": ("时间到", "時間到"),
    "Today’s page is written.": ("今天的这一页写好了。", "今天的這一頁寫好了。"),
    "Too few days to compare": ("天数太少，无法比较", "天數太少，無法比較"),
    "Trying on %@.": ("正在试穿%@。", "正在試穿%@。"),
    "Trying on %@. Pages to go: %lld": ("正在试穿%@，还差 %lld 页。", "正在試穿%@，還差 %lld 頁。"),
    "Wardrobe": ("衣橱", "衣櫥"),
    "We can still write that day.": ("那一天还可以补写。", "那一天還可以補寫。"),
    "Week": ("周", "週"),
    "Weekly Goal": ("每周目标", "每週目標"),
    "What are you working on? I’ll read.": ("你在忙什么？我来看书。", "你在忙什麼？我來看書。"),
    "What changed": ("有什么变化", "有什麼變化"),
    "What changed?": ("有什么变化？", "有什麼變化？"),
    "What Changed?": ("有什么变化？", "有什麼變化？"),
    "What do you want to ask?": ("你想问什么？", "你想問什麼？"),
    "What You Wrote": ("你写下的", "你寫下的"),
    "Who it’s with": ("和谁", "和誰"),
    "Window": ("窗边", "窗邊"),
    "Write Today’s Page": ("写今天的一页", "寫今天的一頁"),
    "Written": ("已写", "已寫"),
    "You’re in Club. Thank you for keeping Piru going.": (
        "你已加入 Club。谢谢你让 Piru 继续走下去。",
        "你已加入 Club。謝謝你讓 Piru 繼續走下去。",
    ),
    "Your questions, what changed, and your answers since the last visit. You choose what is on it.": (
        "你的问题、有什么变化，以及上次就诊以来的回答。内容由你选择。",
        "你的問題、有什麼變化，以及上次就診以來的回答。內容由你選擇。",
    ),
    # Onboarding unslop pass
    "Stays on this device, with no account.": (
        "保存在此设备上，无需账号。",
        "儲存在此裝置上，無需帳號。",
    ),
    "Skip to Journal": (
        "直接进入日记",
        "直接進入日記",
    ),
    "iCloud Backup Found": (
        "发现 iCloud 备份",
        "找到 iCloud 備份",
    ),
    "Sample day in your journal": (
        "日记中的一天示例",
        "日記中的一天範例",
    ),
    "Which hormone?": (
        "哪种激素？",
        "哪種荷爾蒙？",
    ),
    "Scan Box": (
        "扫描药盒",
        "掃描藥盒",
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
    "Estimated caffeine": (
        "估算咖啡因含量",
        "估算咖啡因含量",
    ),
    "Estimated alcohol": (
        "估算酒精含量",
        "估算酒精含量",
    ),
    "Optional Reminder": (
        "可选提醒",
        "選用提醒",
    ),
    "Remind Me Tomorrow": (
        "明天提醒我",
        "明天提醒我",
    ),
    "Reminder set for tomorrow": (
        "已设为明天提醒",
        "已設為明天提醒",
    ),
    "Notifications are off. Enable them in Settings.": (
        "通知已关闭。请在“设置”中开启。",
        "通知已關閉。請在「設定」中開啟。",
    ),
    "Review yesterday's log": (
        "回顾昨天的记录",
        "回顧昨天的紀錄",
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
    "Open Settings ▸ Devices & Backup ▸ Your Devices there to show a code.": (
        "在另一台设备上打开“设置 ▸ 设备与备份 ▸ 你的设备”以显示代码。",
        "在另一部裝置上開啟「設定 ▸ 裝置與備份 ▸ 你的裝置」以顯示代碼。",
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
    "Catalog Mode": ("目录模式", "目錄模式"),
    "All substances by effect family, with generic names.": (
        "按作用类别展示全部物质，使用通用名。",
        "按作用類別展示全部物質，使用通用名。",
    ),
    "Approved medicines and supplements, local brand names first, with recreational and research compounds hidden.": (
        "获批药物与补充剂，优先显示本地商品名，隐藏娱乐性与研究用化合物。",
        "核准藥物與補充劑，優先顯示本地商品名，隱藏娛樂性與研究用化合物。",
    ),
    "Medical shows approved medicines and supplements with local brand names first, and hides recreational and research compounds from browse and search. Full shows the entire catalog.": (
        "“医疗”模式显示获批药物与补充剂，优先显示本地商品名，并在浏览和搜索中隐藏娱乐性与研究用化合物。“完整”模式显示全部目录。",
        "「醫療」模式顯示核准藥物與補充劑，優先顯示本地商品名，並在瀏覽和搜尋中隱藏娛樂性與研究用化合物。「完整」模式顯示全部目錄。",
    ),
    'No approved medicines or supplements match "%@".': (
        "没有与“%@”匹配的获批药物或补充剂。",
        "沒有與「%@」相符的核准藥物或補充劑。",
    ),
    "Switch to Full Catalog": ("切换到完整目录", "切換至完整目錄"),
    "Pick all that apply. Stays on this device, with no account.": (
        "可多选。数据仅保存在此设备，无需账号。",
        "可多選。資料僅儲存在此裝置，無需帳號。",
    ),
    "Which catalog fits best?": ("哪种目录更适合你？", "哪種目錄更適合你？"),
    "Switch anytime in Library or Settings.": (
        "随时可在物质库或设置中切换。",
        "隨時可在物質庫或設定中切換。",
    ),
    "Approved medicines and supplements, local brand names first. Hides recreational and research compounds from browse and search.": (
        "获批药物与补充剂，优先显示本地商品名。在浏览和搜索中隐藏娱乐性与研究用化合物。",
        "核准藥物與補充劑，優先顯示本地商品名。在瀏覽和搜尋中隱藏娛樂性與研究用化合物。",
    ),
    "Every substance by effect family, using generic names. Includes medicines, supplements, and everything else.": (
        "按作用类别展示所有物质，使用通用名。包含药物、补充剂及其他全部内容。",
        "按作用類別展示所有物質，使用通用名。包含藥物、補充劑及其他全部內容。",
    ),
    "Import Existing Journal": ("导入已有日记", "匯入現有日記"),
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
    "Next 1 day": ("接下来 1 天", "接下來 1 天"),
    "Next %lld min": ("接下来 %lld 分钟", "接下來 %lld 分鐘"),
    "Next %lldh": ("接下来 %lld 小时", "接下來 %lld 小時"),
    "Next %lldh %lldm": ("接下来 %1$lld 小时 %2$lld 分钟", "接下來 %1$lld 小時 %2$lld 分鐘"),
    "Over 1 day": ("历时 1 天", "歷時 1 天"),
    "Over %lld min": ("历时 %lld 分钟", "歷時 %lld 分鐘"),
    "Over %lldh": ("历时 %lld 小时", "歷時 %lld 小時"),
    "Over %lldh %lldm": ("历时 %1$lld 小时 %2$lld 分钟", "歷時 %1$lld 小時 %2$lld 分鐘"),
    "Last 1 day": ("过去 1 天", "過去 1 天"),
    "Last %lld min": ("过去 %lld 分钟", "過去 %lld 分鐘"),
    "Last %lldh": ("过去 %lld 小时", "過去 %lld 小時"),
    "Last %lldh %lldm": ("过去 %1$lld 小时 %2$lld 分钟", "過去 %1$lld 小時 %2$lld 分鐘"),
    "over %@": ("历时 %@", "歷時 %@"),
    "Not from stock": ("不计入库存", "不計入庫存"),
    "Keeps this dose out of your tracked inventory.": (
        "此剂量不会从追踪库存中扣除。",
        "此劑量不會從追蹤庫存中扣除。",
    ),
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
    "Before your schedule started. Tap any row to log a dose for this day.": (
        "早于计划开始日期。轻点任一行即可为这一天补录剂量。",
        "早於排程開始日期。點一下任一列即可為這一天補錄劑量。",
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
    "A lab level can only be interpreted with its draw time: for cypionate and enanthate, measure midway between injections; for undecanoate, measure at trough, just before the next dose.": (
        "化验水平必须结合采血时间来解读：环戊丙酸酯和庚酸酯应在两次注射的中点检测；十一酸酯应在谷值检测，即下一次给药之前。",
        "檢驗濃度必須配合抽血時間來判讀：環戊丙酸酯和庚酸酯應在兩次注射的中點檢測；十一酸酯應在谷值檢測，即下一次注射之前。",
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
    "Adjust if your levels tend to be higher or lower than average. Adding a blood test replaces this manual adjustment.": (
        "如果你的水平通常高于或低于平均，可在此调整。添加血检结果后将取代这项手动调整。",
        "如果你的濃度通常高於或低於平均，可在此調整。新增抽血檢驗結果後將取代這項手動調整。",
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
    "Levels vary widely between people, so an uncalibrated curve is a rough estimate, not a lab measurement. Retest after any change in dose, ester, interval, or site.": (
        "个体间水平差异很大，因此未校准的曲线只是粗略估算，并非化验结果。更改剂量、酯类、间隔或注射部位后请重新检测。",
        "個體間濃度差異很大，因此未校準的曲線只是粗略估算，並非檢驗結果。更改劑量、酯類、間隔或注射部位後請重新檢測。",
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
    "Paid skins are only in the App Store version now. Skins you buy or redeem there are yours to keep.": (
        "付费皮肤目前仅在 App Store 版提供。在那里购买或兑换的皮肤永久归你。",
        "付費皮膚目前僅在 App Store 版提供。在那裡購買或兌換的皮膚永久歸你。",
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
    "Piru cannot assess emergencies. Call or text a service below to reach a trained responder.": (
        "Piru 无法评估紧急情况。请拨打或发短信联系下方服务，与受过培训的应急人员取得联系。",
        "Piru 無法評估緊急情況。請撥打電話或傳送簡訊聯繫下方服務，與受過訓練的應變人員取得聯繫。",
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
    "Piru has moved to a new app. Install it on this device, and your journal, medications, and settings transfer automatically the first time you open it. Nothing here is deleted.": (
        "Piru 已迁移至新 App。安装到本设备后，首次打开时你的日记、用药和设置会自动迁移过去。这里的数据不会被删除。",
        "Piru 已移轉至新 App。安裝到本裝置後，首次開啟時你的日記、用藥和設定會自動移轉過去。這裡的資料不會被刪除。",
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
    "Record the time since your last injection when your blood is drawn. Peak and trough levels differ substantially, and the model compares each result against your logged dose times.": (
        "采血时记下距上次注射的时间。峰值与谷值水平差异很大，模型会将每次结果与你记录的注射时间对照。",
        "抽血時記下距上次注射的時間。峰值與谷值濃度差異很大，模型會將每次結果與你記錄的注射時間對照。",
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
    "This model estimates hormone levels and never suggests a dose or target. Your lab results fit the model to your measurements, which does not establish accuracy between blood draws. The reference lines are set by you.": (
        "此模型仅估算激素水平，从不建议剂量或目标。化验结果会让模型拟合你的实测值，但不代表两次采血之间的估算同样准确。参考线由你自己设定。",
        "此模型僅估算荷爾蒙濃度，從不建議劑量或目標。檢驗結果會讓模型擬合你的實測值，但不代表兩次抽血之間的估算同樣準確。參考線由你自己設定。",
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
    "Med identity": ("用药标识", "用藥識別"),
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
    "See how much you have left of what you track.": (
        "查看你追踪的物品还剩多少。",
        "查看你追蹤的物品還剩多少。",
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
    "%@%% ABV": ("%@%% 酒精度", "%@%% 酒精度"),
    "≈ %@ g · ≈ %@ drinks": ("≈ %1$@ g · ≈ %2$@ 标准杯", "≈ %1$@ g · ≈ %2$@ 標準杯"),
    "%@ mL · %@%%": ("%1$@ 毫升 · %2$@%%", "%1$@ 毫升 · %2$@%%"),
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
    Keep it to the handful you actually added; Xcode folds them into its
    collation order on the next open.
    """
    insert_keys = insert_keys or set()
    data = json.loads(catalog_path.read_text(encoding="utf-8"))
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
            if value is None:
                continue
            locs = entry.setdefault("localizations", {})
            if isinstance(value, tuple):
                locs[lang] = {"variations": {"plural": plural_variations(value)}}
            else:
                locs[lang] = {"stringUnit": {"state": "translated", "value": value}}
            # Xcode keeps a key's languages sorted; so does a run without xcodebuild.
            entry["localizations"] = dict(sorted(locs.items()))

    # English-only keys still lacking a translation in T (informational).
    missing = [
        key
        for key, entry in strings.items()
        if key.strip() and "localizations" not in entry and key not in translations
    ]

    catalog_path.write_text(serialize_catalog(data), encoding="utf-8")
    return translated_count, added, missing


CANONICAL_LANGUAGES = ("zh-Hans", "zh-Hant", "es", "es-ES", "ko", "ja", "fr", "pt-BR", "ru", "tr")


def canonicalize_catalogs(project_path: Path, languages=CANONICAL_LANGUAGES) -> bool:
    """Let Xcode re-collate every catalog key into its canonical order.

    `apply_translations` appends new `insert_keys` at the end of the catalog.
    Xcode stores keys in an ICU-collated order Python can't reproduce, and
    `xcstringstool sync` stales or drops live strings outside the build graph
    (see AGENTS.md). An `xcodebuild -exportLocalizations` →
    `-importLocalizations` round-trip rewrites every project `.xcstrings` in
    the order the IDE itself writes. It is idempotent and non-destructive (no
    keys dropped, stale marks and untranslated entries kept), so committing its
    output stops the IDE from reordering the file on the next build.

    Returns True on success, False if xcodebuild isn't available or fails (in
    which case the script's own serialization is left in place untouched).
    """
    if not project_path.exists():
        print(f"  (skipped canonicalize: {project_path} not found)")
        return False

    # A contributor on Linux, or on a Mac without Xcode, still gets the Python
    # serialization above; only the round-trip itself needs xcodebuild.
    if shutil.which("xcodebuild") is None:
        print("  (skipped canonicalize: no xcodebuild — leaving the script's order)")
        return False

    # Both steps compile the project to read its strings. With DERIVED_DATA set, they reuse that
    # folder's modules and packages; without it xcodebuild starts a cold folder keyed to the
    # checkout's path, and each import rebuilds it.
    # xcodebuild takes -derivedDataPath only beside a scheme.
    shared: list[str] = []
    if derived := os.environ.get("DERIVED_DATA"):
        shared += ["-scheme", "Piru", "-derivedDataPath", derived]
        packages = Path(derived).parent / "SourcePackages"
        if packages.is_dir():
            shared += ["-clonedSourcePackagesDirPath", str(packages)]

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
            print("  (xcodebuild unavailable; leaving Python output in place)")
            return False
        if result.returncode != 0:
            print("  (canonicalize failed at export — leaving Python output in place)")
            print(result.stderr.strip()[-500:])
            return False

        for lang in languages:
            xcloc = tmp_path / f"{lang}.xcloc"
            if not xcloc.exists():
                print(f"  (canonicalize: no {xcloc.name} produced — skipping)")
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
                print(f"  (canonicalize failed at import of {lang})")
                print(imp.stderr.strip()[-500:])
                return False

    return True


sys.path.insert(0, str(Path(__file__).resolve().parent / "localization"))
from ja_moa_translations import JA_MOA  # noqa: E402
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

if __name__ == "__main__":
    project_root = Path(__file__).resolve().parent

    # Brand-new strings added from the CLI that Xcode hasn't extracted into the
    # catalog yet. List them here so they get inserted; clear once Xcode has
    # picked them up on a real build (after which they're update-only).
    NEW_KEYS: set[str] = {
        "Uses a separate Piru passcode; your phone's screen lock does not unlock Piru.",
        "%@ isn't in Sharing yet. Accepting this session also adds them so you can share back.",
        "%@ is already in Sharing.",
        "Hide Details shows only times in notifications, omitting substance names and doses.",
        "Hide Details shows only times in notifications, omitting substance names and doses. On this version of Android, hiding Piru in recent apps also blocks screenshots while Lock Piru is on.",
        "“What Changed?” can then count from that day.",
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
        "Older studies used radioimmunoassay; modern LC-MS/MS reads lower. Calibrating to your own results absorbs the difference.",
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
        "Piru is on the App Store",
        "It's the same app with the same journal. Install it from the App Store and it replaces this one, keeping everything you've logged.",
        "From now on, updates come mainly through the App Store.",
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
        "Activated by CYP2D6",
        "Cleared by CYP2D6",
        "CYP2D6 converts %@ into an active metabolite.",
        "CYP2D6 is the main enzyme clearing %@ from the body.",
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
        # LegacyHandoff notices
        "Piru has moved",
        "Piru now lives in a new app. Install it on this device and the first time you open it, your journal, meds and settings come across on their own. Nothing here is deleted.",
        "Your journal has moved",
        "The new Piru app already has your journal. Open it there to keep logging.",
        "Open in TestFlight",
        "Your journal came with you",
        "Everything from the old Piru app is here: your journal, meds and settings. Once you've looked it over, you can delete the old app.",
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
    }

    NEW_KEYS.update(
        {
            "substance.wiki timelines",
            "Study data table",
            "Units unknown",
            "Reported total",
            "Route unknown",
            "Participants: %lld",
            "Clock origin",
            "Study dose (µg base)",
            "After-effects",
            "Study timeline",
            "Reference %lld",
            "Response threshold (% of individual maximum)",
            "This source entry has a recorded timing or route concern.",
            "Participant range",
            "Study statistics describe this condition, not a prediction of your session. The maximum response is a time point, not a peak plateau.",
            "Published timing illustration, read with every phase counted from the dose. It draws your session's curve only when no other source describes this route; unknown timings are not estimated.",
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
            "Tap beer can spike blood pressure. In 98 beer samples, every bottled or canned one was low in tyramine; the four high enough to matter on an irreversible MAOI (phenelzine, tranylcypromine) were all on tap.",
            "Sertraline and escitalopram showed no added impairment in trials. They did not deepen alcohol's effects on thinking or coordination, though the escitalopram label still advises against drinking.",
            "Added dizziness and drowsiness. Gabapentinoids cause both on their own, and the dronabinol (THC) label warns that drugs causing them add to its effect.",
            "Heart rate and blood pressure add up. THC raises heart rate on its own, and the dronabinol (THC) label advises against combining it with amphetamines and similar stimulants.",
            "Severe respiratory depression. The sodium oxybate (GHB) label lists sedating anti-epileptic drugs among the depressants that raise its risk of respiratory depression and death, and the pregabalin label warns of the same.",
            "Seizure risk at heavy doses. Pregabalin overdoses have caused seizures, and the amphetamine label warns that stimulants can lower the seizure threshold.",
            "Serotonin syndrome risk. A serotonin-raising drug stacked with a stimulant; the amphetamine label warns about this pairing.",
            "Sudden unconsciousness and slowed breathing. The sodium oxybate (GHB) label warns that general anesthetics and other depressants raise its risk of respiratory depression and death.",
            "Severe drop in blood pressure. Both relax blood vessels through the same nitric oxide pathway, which can cause fainting or starve the heart of oxygen. The sildenafil label rules out nitrates and nitrites, poppers included, in any form.",
        }
    )
    NEW_KEYS.update(
        {
            "Search scope",
            "Calibration",
            "Feeling, energy and dopamine curves based on the entries this model supports.",
            "Modeled dopamine (solid) and the level it adapts to (dashed). Above that level the model reads reward; below it, comedown once the stores run low.",
            "Dopamine stores",
            "How full the modeled vesicle stores are. Releasers draw them down; synthesis refills them, slower while dopamine is still high.",
            "resting",
            "full",
            "Peaks about %@ after the first dose",
            "Lowest at %@ full, about %@ after the first dose",
            "Amphetamine-type releasers move dopamine out of its storage vesicles into the cell and push it out through the dopamine transporter, running in reverse.",
            "In the model, releasers draw the stores down and reuptake blockers leave them full. Synthesis refills them, slower while dopamine is raised and faster the longer they have been low. A releaser lifts dopamine less as the stores empty, so a repeat dose while they are low lifts it less than the first.",
            "Dopamine adapts toward its recent level. Above that level the model reads reward; below it, once the stores run low, comedown.",
            "1 day ago",
            "%lldh %lldm ago",
            "Discard Note",
            "Discard Summary",
            "Add Session Note",
            "Opens Piru on a new note, or the summary, of your most recent session.",
            "Add ${kind} to the latest session",
            "There is no session to add a note to yet.",
            "Note Kind",
            "Counted from your %@ dose",
            "^[%lld combination](inflect: true)",
            "Paired both ways. You can send each other sessions.",
            "Unlock to Open Your Journal",
            "Piru couldn't open your journal file this time, so these counts are of temporary storage. The file is kept on this device, and anything logged now is gone when Piru closes.",
        }
    )
    NEW_KEYS.update(
        {
            "Minutes for each phase. Leave a phase blank to skip it; the timeline will interpolate from what you provide. A blank Total is the sum of the phases.",
            "Crushed (taken as immediate release)",
            "%@ · crushed",
        }
    )
    NEW_KEYS.update(
        {
            "%@ answered, but keeps no files over WebDAV at this address.",
            "Backing up here replaces it. Merge it first to keep entries it has and your journal lacks. If another device backs up here, give this one its own folder or user.",
            "Change Server…",
            "Encrypted on %@.",
            "Encrypted on Your Server",
            "Enter the server's address, like backup.example.org.",
            "Enter the server's password again to keep backing up.",
            "Password",
            "Piru connects to a backup server over https only.",
            "Restore from Your Server…",
            "Saved each time you leave the app, encrypted on this device first. Turning this off leaves the last backup on the server.",
            "The server didn't accept the user name or password.",
            "The server has no room for the backup.",
            "The server refused the backup (error %lld).",
            "There's no Piru backup on the server.",
            "This Server Holds a Piru Backup",
            "Turn Off Server Backup",
            "User Name",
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
            "The new total reads as a full supply on the supply bar.",
            "The new totals read as a full supply on the supply bar.",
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
            "Opens Piru on Inventory, Interactions, the Timeline or My Meds.",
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
            "One of you scans the other's invite. Nothing is shared until you choose what.",
            "They scan your invite. Nothing is shared until you choose what.",
            "Send your invite, or add theirs. Nothing is shared until you choose what.",
            "%@ opened your invite. Nothing is shared until you choose what.",
            "Opened your invite",
        }
    )
    NEW_KEYS.add("^[%lld result](inflect: true)")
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
            "Blood level, in multiples of the peak after %@",
            "by %@",
            "Ceiling",
            "Compared with no tolerance, in the model. The curves assume nothing more is logged. Under %@ counts as near baseline.",
            "Compared with no tolerance, in the model. The solid line projects your scheduled My Meds doses; the dashed line is the model with no further doses. Under %@ counts as near baseline.",
            "Daily dose, in multiples of the lowest one measured: %@ mg gabapentin, %@ mg pregabalin.",
            "Each curve is a percentage of its own peak.",
            "Floor",
            "Less effect from a usual dose",
            "Near baseline",
            "Near baseline around %@",
            "Near baseline now",
            "Near baseline now with no further doses",
            "No entries match the substance filter in this range.",
            "No logged dose still counts toward a mechanism this model follows. The model sees only what is logged, so an empty screen says nothing about your actual tolerance.",
            "Nothing above baseline",
            "Now %@ %@",
            "Overlap end",
            "Overlap start",
            "Plateaus around %@, %@× one dose, reached %@; now %@",
            "Reached",
            "Settles near %@ on your My Meds schedule",
            "Share of the dose absorbed",
            "Showing %lld of %lld",
            "Still falling at the end of the window on your My Meds schedule",
            "Still rising at the end of the window on your My Meds schedule",
            "The modeled level from now, fading over the time shown.",
            "Tomorrow",
            "Total taken this range",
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
            "Buy once, keep forever. Skins keep Piru independent: no ads, no subscription, and every feature free.",
            "common or more",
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
            "Modeled from your logged doses: receptor drive, not how you feel.",
            "before %@",
            "after %@",
            "Widgets switch at their next refresh.",
            "Help and suggestions",
            "Substance colors, the timeline and charts stay the same.",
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
            "Shown From",
            "Shulgin Scale",
            "The Idea",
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
            "Universal Recovery Basics",
            "Heart rate on this graph",
            "Turn On",
            "This device",
            "Full supply",
            "One dose",
            "Warn below",
            "Changing On hand is logged as a correction. 0 turns a row off.",
            "Known risks for any combination",
            "Nothing flagged for what's active now",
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
            "System uses your device’s language. Widgets switch at their next refresh.",
        }
    )
    NEW_KEYS.update(
        {
            "Stock of",
            "Doses of the chosen form come off this item. An item set to Any takes the rest.",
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
            "Opens Piru with a dose staged in the quick log, ready to review and save.",
            "Leave empty to open the dose editor on the usual dose.",
            "The substance's usual unit for the route when empty.",
            "The substance's usual route when empty.",
            "Now when empty.",
            "What was eaten before an oral dose.",
            "Log ${amount} ${unit} of ${substance}",
            "Start a dose log for ${substance}",
            "Logged %@.",
            "Piru does not know a substance named “%@”.",
            "The journal could not be opened.",
            "Custom substance",
        }
    )
    NEW_KEYS.update({"Nothing Staged", "Choose a dose on the left, or search for a substance."})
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
            "Next in rotation",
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
            '"How is it going?" at set points in a session, each opening a timestamped note. Off unless you turn it on, for one session or for every session.',
            "Check In on Every Session",
            "A session starts its check-ins as soon as you log a dose with a course to report on. The times follow what you took and move when you take more. Change or stop them from the session's menu.",
        }
    )
    # Combination products.
    NEW_KEYS.update(
        {
            "Type",
            "Compound",
            "Combination",
            "Product name (e.g. Co-codamol)",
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
            "Measured",
            "Volume of %@",
            "Part of %@ · %@ mL",
            "Leave empty to log the dose with its amount unknown. For a combination product, the number of units taken, or the volume in mL for a liquid.",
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
            '"%@" already names a substance. Choose another name for this product.',
            "Single compound",
            "Compounded",
            "Solid",
            "Logged as a whole: one pick records each component.",
            "Your Products",
            "Products you made, ready to add as a med.",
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
            "No date in the file settles which number is the day, so dates are read as %@.",
            "Dates disagree on their order: %lld read day first, %lld month first. Check the date order.",
            "Not in Piru's library, kept as written: %@.",
            "Latitude and longitude are read the other way round, because the sheet's own map links put them that way.",
            "Latitude and longitude are read the other way round, because the latitude column has values past 90°.",
            "Latitude and longitude are read the other way round.",
            "Coordinates outside the map were left off: rows %@.",
            "Doses Piru couldn't read are imported as unknown doses, with the text kept in their notes: rows %@.",
            "Rows with no time of day are placed at noon: rows %@.",
            "Row %lld: no substance",
            "Row %lld: no date",
            "Row %lld: “%@” isn't a date Piru can read",
            "The sheet's map links put latitude and longitude the other way round from its column labels.",
            "The latitude column has values past 90°, which only a longitude can have.",
            "Turn this on if places land in the wrong part of the world.",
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
            "Bring in a dose log you kept in Google Sheets, Excel or Numbers. Export it as CSV, then choose the file. Piru reads its columns and shows you what it found before anything is saved.",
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
            "No date in this file settles which number is the day. Check a date you know.",
            "Dates in this file disagree on their order. The more common one is chosen.",
            "Swap Latitude and Longitude",
            "Decimal Mark",
            "Comma (1,5)",
            "Point (1.5)",
            "“%@” could be a decimal or a number in thousands. Choose the decimal mark this file uses.",
            "Numbers like 1,250 read as a decimal or in thousands. They are read with a decimal comma, so 1,250 is 1.25. Check the decimal mark: rows %@.",
            "Numbers like 1,250 read as a decimal or in thousands. They are read with a decimal point, so 1,250 is 1250. Check the decimal mark: rows %@.",
            "Doses to import",
            "Rows left out",
            "Rows read",
            "Nothing is saved until you tap Import.",
            "Worth Checking",
            "First Doses",
            "Left Out",
            "And %lld more.",
            "Map location",
            "Import Spreadsheet…",
            "A CSV or TSV dose log from Google Sheets, Excel or Numbers",
            "Spreadsheet (CSV)",
            "One row per dose, for Excel, Numbers or Google Sheets. Imports back into Piru",
            "Piru, PsychonautWiki, a spreadsheet, or an encrypted backup",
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
            "Record for %@",
            "Record %lld Entries for %@",
            "Put each person's doses in",
            "Doses taken together become one shared session per person. A person set to Skip is left out.",
            "This file has doses for one person",
            "This file has doses for %lld people",
            "^[%lld experience](inflect: true)",
            "Unnamed",
            "You",
            "Put %@'s doses in",
            "This Profile",
            "Everyone",
            "Everyone puts every profile's doses in one file, each under its person's name.",
            "Everyone puts every profile's journal in one file. Importing it brings each one back as its own profile.",
            "Profiles match by ID, so a renamed profile is still the same person. Pick how each one comes back.",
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
            "This share was made by a newer Piru. Update to open it.",
            "This share came from one of your own journals.",
            "%@'s code has changed since you paired. Scan their code again to keep sharing.",
            "That's your own code. Scan the other person's.",
            "Your pairing code",
            "They scan this code, and you scan theirs.",
            "Scan Their Code",
            "Scan from Photo",
            "Paste Link",
            "Share Link",
            "Change Your Name",
            "A photo of their code or their link works too. After pairing, compare check codes to be sure it's theirs.",
            "The other person sees this name beside your sessions. A new name reaches them with the next session you send.",
            "No Pairing Code Found",
            "This picture has no Piru pairing code in it.",
            "The copied text has no Piru pairing link in it.",
            "Check Code",
            "Compare this with the code on %@'s phone, in person or on a call. If they match, nobody swapped your codes on the way.",
            "Already paired with %@",
            "Nothing changes. Their name and picture update when they next send you a session.",
            "You already paired with %@",
            "This code is from a different phone. Pair only if %@ is with you and you scanned it from their phone, then compare check codes.",
            "Pair Anyway",
            "This is from a different phone. Add it only if you know who sent it.",
            "If %@ already scanned your code, you're paired both ways. If not, show them yours.",
            "The check code shows here once %@ sends you a session.",
            "Pair",
            "Piru couldn't make a pairing code: the Keychain is locked or unavailable.",
            "Scanner Unavailable",
            "Point the Camera app at their code instead. It opens in Piru.",
            "Pair with someone first: you each scan the other's code, once, in person.",
            "Sends your doses, notes and body weight from this session, sealed so only they can open it.",
            "Pair with Someone",
            "Share With",
            "Share With…",
            "Piru Session",
            "Send",
            "Paired %@",
            "Unpair",
            "People",
            "People on other phones you share sessions with. Unpairing removes the sessions they sent.",
            "Unpair %@?",
            "The sessions %@ sent are removed from this phone.",
            "Couldn't Open",
            "Nothing Here",
            "Pair with %@?",
            "You'll be able to send each other sessions. Each of you sees only what the other sends.",
            "Paired with %@",
            "If %@ hasn't scanned your code yet, show it now so they can send you sessions too.",
            "Show Your Code",
            "Paired",
            "%@ shared a session",
            "Add to Your Journal",
            "You haven't paired with %@. Adding pairs you, so you can share back.",
            "Shows beside your session from the same time. Their doses stay out of your own curves and stats.",
            "Shared Session",
            "Added %@'s session",
            "You logged nothing around then. Once you do, ask %@ to send it again.",
            "It shows beside your session from the same time.",
            "Open Session",
        }
    )
    NEW_KEYS.update(
        {
            "Your name",
            "Save Name",
            "Your Name",
            "The other person sees this name beside your sessions.",
        }
    )
    NEW_KEYS.update(
        {
            "%@'s code has changed",
            "Pair again only if %@ is with you and you scanned this from their phone. A code sent to you could be someone else's.",
            "Pair Again",
        }
    )
    # Profiles: shared stock and your name
    NEW_KEYS.update(
        {
            "Shared with",
            "Their doses come off this stock too. Only you can change who shares it or delete it.",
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
            "Your iPhone passcode doesn't open Piru.",
            "Your iPad passcode doesn't open Piru.",
            "Your Mac password doesn't open Piru.",
            "Your phone's screen lock doesn't open Piru.",
            "Outside Piru",
            "Hide Details",
            "Blur in App Switcher",
            "Notifications, widgets and the Live Activity show the time, never what or how much.",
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
            "That passcode is taken. Pick another.",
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
            "Device Backups",
            "Journal Left Out",
            "Journal Included",
            "Left Out",
            "Protect with a Passphrase Instead",
            "Use iCloud Keychain Instead",
            "Enter Passphrase",
            "Couldn't Change the Backup Key",
            "Waiting for iCloud Keychain",
            "Restore Your Journal",
            "Your journal is in Piru's encrypted backup on this device. Your passphrase opens it.",
            "Piru couldn't read the backup on this device. It stays as it is, and no new backup replaces it until it opens.",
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
    NEW_KEYS.update(
        {
            "Seal When iPhone Locks",
            "Seal When iPad Locks",
            "Nothing reads your journal while iPhone is locked. Details stay hidden, and Apple Watch doses arrive after you unlock.",
            "Nothing reads your journal while iPad is locked. Details stay hidden, and Apple Watch doses arrive after you unlock.",
        }
    )
    # Backup to a folder and the Back Up Piru shortcut
    NEW_KEYS.update(
        {
            "Piru can't make a backup right now.",
            "Piru can also save the same encrypted backup to a folder you pick, in Files or a cloud app like Nextcloud or Dropbox, each time you leave the app. The **Back Up Piru** shortcut makes the same file for an automation.",
            "Saved each time you leave the app, sealed with the same key as your iCloud backup. Turning this off leaves the last backup in the folder.",
            "This Folder Holds a Piru Backup",
            "Merge It, Then Back Up Here",
            "Replace It",
            "Backing up here replaces it. Merge it first to keep entries it has and your journal lacks.",
            "This device's key doesn't open it, and backing up here replaces it. To keep its entries, import it first with Import….",
            "Back Up Piru",
            "Makes an encrypted backup of your journal, sealed with the same key as your iCloud backup, for the shortcut to save wherever you choose.",
            "Unlock your iPhone to back up Piru.",
            "On My iPhone",
            "On My iPad",
        }
    )
    # What device backups carry: the journal, the encrypted backup, or nothing
    NEW_KEYS.update(
        {
            "Device Backups Carry",
            "Your Journal",
            "Encrypted Backup",
            "Nothing",
            "Nothing Included",
            "Backups of this device carry your journal as it is.",
            "Keep Settings",
            "Settings Only",
            "Backups of this device carry only Piru's settings. If you lose this device or erase it, only iCloud Backup or your backup folder can bring your journal back.",
            "Backups of this device carry only Piru's settings. If you lose this device or erase it, none of your journal will be restored.",
            "Backups of this device carry nothing of Piru. If you lose this device or erase it, only iCloud Backup or your backup folder can bring your journal back.",
            "Backups of this device carry nothing of Piru. If you lose this device or erase it, Piru starts again empty.",
            "Everything Piru stores in the app on this device.",
        }
    )
    # Device backups: opt-in, the backup key by hand
    NEW_KEYS.update(
        {
            "Keep Journal Out of Device Backups",
            "Backups of this device carry your journal as it is. With this on, they carry Piru's encrypted backup of it instead.",
            "Backups of this device carry Piru's encrypted backup in place of your journal. Its key travels in iCloud Keychain. With iCloud Keychain off, keep a copy of the key.",
            "Backups of this device carry Piru's encrypted backup in place of your journal. Your passphrase opens it.",
            "Your journal stays in backups of this device until Piru's encrypted backup can restore it on another one. Sign in to iCloud, or protect the backup with a passphrase.",
            "Backup Key",
            "Show Backup Key",
            "Enter a Backup Key",
            "Enter the Backup Key",
            "Use Key",
            "Your journal is in Piru's encrypted backup on this device. It opens as soon as iCloud Keychain brings the key, or when you enter the key yourself.",
            "Keep it where you keep passwords. Anyone who has it can open your Piru backups.",
            "The 64 characters another of your devices shows under Show Backup Key. Piru's backups on this device are sealed with it from then on.",
            "That isn't a Piru backup key. A key is 64 characters: digits and the letters A to F.",
            "That key doesn't open this backup.",
            "This backup opens with the backup key of the device that made it: the 64 characters that device shows under Show Backup Key.",
            "This device doesn't have the key for this backup yet. iCloud Keychain brings it from your other devices, or you can enter it in Privacy ▸ Device Backups.",
            "When on, Piru encrypts your journal with your backup passphrase and saves it to your private iCloud Drive each time you leave the app. It's end-to-end encrypted: **neither Apple nor Piru can read it**. It restores on your other devices with the passphrase.",
            "Everything Piru stores in the app on this device. Backups of this device carry Piru's encrypted backup in place of your journal.",
            "Everything Piru stores in the app on this device. Backups of this device include it.",
        }
    )
    # Device backups: the key section's notes
    NEW_KEYS.update(
        {
            "The key opens Piru's encrypted backups. It travels in iCloud Keychain, and a copy of your own opens them where iCloud Keychain doesn't reach.",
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
            "An example: one dose of amphetamine by mouth, as the model estimates it.",
            "One dose, as the model draws it. The good feeling peaks around hour %lld, the weight around hour %lld.",
            "You take a dose. Dopamine goes up and stays up for hours.",
            "Your brain gets used to it.",
            "What feels good is the gap between the two.",
            "So it feels best on the way up. Two hours after the peak, dopamine is down %@ and the good feeling is down %@.",
            "The dose also uses up dopamine stores. They take hours to refill.",
            "While the stores are low you feel a weight: tense and restless.",
            "Energy comes first. It dips while the stores are low, then outlasts the good feeling.",
            "The same dose again at hour %lld: dopamine goes %@ higher, it feels %@ better than the first time, and the weight is %@× heavier.",
            "The same dose again at hour %lld: dopamine goes %@ higher, it feels %@ less good than the first time, and the weight is %@× heavier.",
            "The same dose again at hour %lld: dopamine goes %@ higher, it feels no better than the first time, and the weight is %@× heavier.",
            "Previous step",
            "Next step",
            "Pause",
            "Play the explanation · %@",
            "Replay",
            "Play",
            "Step",
            "what your brain is used to",
            "the gap",
            "weight",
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
            "Piru is free, with no ads, no account and no subscription. If it's useful to you, you can help keep it going.",
        }
    )
    # Sync: the onboarding step, Settings ▸ Data and How Encryption Works
    NEW_KEYS.update(
        {
            "Sync your journal",
            "Keep your journal on your other devices, and share it with people you choose. Sync stays off until you turn it on.",
            "Sealed on this device",
            "Each change is encrypted here and sealed to your other devices and the people you share with.",
            "Deleted once delivered",
            "Piru's relay only passes sealed changes along and deletes each one once it's delivered, so neither Piru nor anyone in between can read or change them.",
            "You choose who",
            "Your other devices join once sync is on there too. A person sees your journal only after you share it with them.",
            "Turn On Sync",
            "Sync",
            "Each change is signed with Ed25519 and encrypted with its own ChaCha20-Poly1305 key, which is sealed to every receiving device with HPKE (X25519). A device's keys never leave it.",
        }
    )
    # Sync: joining a device and the device list
    NEW_KEYS.update(
        {
            "Sharing",
            "Keep your journal on your other devices.",
            "Automatic joining is paused because a device was removed. Make sure it's signed out of your Apple Account, then turn it back on.",
            "Turn On Automatic Joining",
            "This device's entries, and everything you log here from now on, go to %@'s journal and its devices.",
            "%@ was removed from this journal earlier. On %@, go to Settings ▸ Sharing and tap Reset Sync, then add it again with a new code.",
            "This device was removed from its journal.",
            "This device was removed from %@'s journal.",
            "Its entries are still here.",
            "Sync was turned off because the device you removed also removed this one. Your entries are kept on this device. To sync again, join with a code from another device.",
            "Your journal is on one other device.",
            "Your journal is on %lld other devices.",
            "Waiting for your other device. Open Piru there.",
            "Joining your journal…",
            "On %lld devices",
            "On this device only",
            "Synced %@",
            "Your Devices",
            "Only your devices have this journal.",
            "Share My Journal",
            "Everything",
            "Sessions together",
            "%@ sees",
            "They see what you share from the moment you tap Share. When you stop sharing, their Piru removes your journal the next time it syncs. Entries they added to it stay with them.",
            "Couldn't share. Check your connection and try again.",
            "Since",
            "Waiting for %@ to open Piru.",
            "Stop Sharing",
            "Stop Sharing?",
            "Their Piru removes your journal the next time it syncs. Entries they added to it stay with them.",
            "Nothing here yet.",
            "%@'s Journal",
            "%@ · Logged by you",
            "Shares their journal with you",
            "%@ shares their journal with you",
            "To share your journal, open someone you've paired with in People.",
            "%@ · since %@",
            "On %lld devices · shared with %@",
            "On this device · shared with %@",
            "Turn Off Sync",
            "Turn Off Sync?",
            "This device stops syncing. Your journal stays here and on your other devices.",
            "Added",
            "Last Synced",
            "%@ is in People now. Nothing was joined.",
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
            "On a device that has your journal, go to Settings ▸ Sharing ▸ Add a Device to get a code.",
            "This Device",
            "Added %@",
            "Add a Device",
            "Join with a Code",
            "Keep Add a Device open on your other device.",
            "Add a device to start syncing.",
            "Paste",
            "Point the Camera app at the code instead. It opens in Piru.",
            "Remove %@?",
            "It stops getting changes from this journal. What's already on it stays there.",
            "Device Added",
            "%@ is getting your journal now.",
            "Not Added",
            "Nothing was shared with the other device. To add it, start again with a new code.",
            "Join code",
            "Expires in %@",
            "On the new device, choose Join with a Code in Piru and type this code, or scan it.",
            "They Match",
            "They Don't Match",
            "Add %@?",
            "Reset Sync",
            "Reset Sync?",
            "This device can't read its list of devices, so sync is off. Reset Sync starts a new journal from what's on this device.",
            "This device starts a new journal from what's on it. Your other devices will need to join again with a code. Nothing on this device is deleted.",
            "Join %@'s journal?",
            "Check that %@ shows these three words.",
            "Joining…",
            "Waiting for %@ to confirm the same words.",
            "Nothing was joined or shared. To join, start again with a new code.",
            "Check that the new device shows these three words.",
            "Sync couldn't start on this device. Unlock it and try again.",
            "A code is a number and three words, like 4 orange tiger lemon.",
            "The code expired. Start again with a new code.",
            "The code didn't work. Start again with a new code.",
            "The other device's answer didn't check out. Start again with a new code.",
            "Joined",
            "Your journal is coming over from your other devices.",
            "Not Joined",
            "Code",
            "Join",
            "Scan Code",
        }
    )
    NEW_KEYS.update(
        {
            "To share your journal, open someone you've paired with in Profiles.",
            "That didn't work. Check your connection and try again.",
            "Leave Journal",
            "Leave %@'s Journal?",
            "Their journal is removed from this device. Entries you logged in it stay, in a new profile.",
            "Your journal and its settings sync between your devices. People you share with get your doses, sessions and notes only.",
            "This device already has entries. Joining adds them, with this device's meds, stock and settings, to %@'s journal, and its devices get them.",
        }
    )
    NEW_KEYS.update(
        {
            "In parentheses: estimated blood alcohol, based on %@",
            "In parentheses: estimated blood alcohol",
            "Add Your Weight",
            "Blood alcohol uses the average %@ until you do.",
            "%@ of %@ %@ remaining, estimated blood alcohol %@",
            "Use the average (%@)",
            "Sleep Horizon",
            "+%@ later",
            "Near habitual bedtime",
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
            "As dopamine falls below the adapted set-point, acute adaptation and remaining wakefulness can pull Feeling below baseline before recovering overnight; deeper dips deepen toward red. Shaded bands show the typical 80% range across human clearance and sensitivity differences.",
            "Energy follows cortical dopamine and norepinephrine with slower adaptation than Feeling, so therapeutic focus holds across extended-release schedules and declines steadily.",
            "Sleep Horizon pairs the Borbély two-process sleep model (homeostatic sleep pressure and circadian rhythm) against autonomic wakefulness drive. Because wakefulness adapts far less than Feeling, sleep can stay pushed back hours after Feeling settles.",
            "Amphetamine-type releasers move dopamine out of storage vesicles into the cell and push it out through the dopamine transporter running in reverse, while reuptake blockers hold dopamine in the synapse without emptying stores.",
            "Single clinical doses leave vesicular stores mostly full; sustained multi-day heavy dosing draws down a slower synthesis reserve.",
            "The model is calibrated on human clinical curves for amphetamine, lisdexamfetamine, methylphenidate, 3-MMC, 2-MMC, and mephedrone, and incorporates manufacturer extended-release schedules (Concerta, Adderall XR, Metadate CD, Ritalin LA, Mydayis) plus adaptive tolerance from your logged history.",
            "These curves illustrate model estimates. They do not measure your feelings, focus, sleep, impairment, or physical safety. Individual metabolism and combinations vary substantially.",
            "An example: one 40 mg dose of amphetamine by mouth at 08:00, as the model estimates it.",
            "One dose, as the model draws it. Feeling peaks around hour %lld, while wakefulness delays sleep by about %@.",
            "You take a dose. Dopamine rises and stays elevated for hours.",
            "Your brain adapts toward that higher level.",
            "Feeling tracks the gap above what your brain has adapted to.",
            "So it feels strongest on the way up. 2 hours after the peak, dopamine is down %@ while Feeling is down %@.",
            "Energy and focus follow a slower clock, declining steadily and outlasting Feeling.",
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
            "In a shared session, a reminder to see how each person is doing, at the turning points of what they logged. Check-ins and quiet hours apply.",
            "Check on %@",
            "You are in a session together. A moment to see how they are doing.",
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
            "Sharing with %@ ends by itself on %@. This device ends it, the next time Piru is open after that.",
            "Someone added for a set time leaves this session by itself when the time is up.",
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
            "What they logged around this time shows on the session's graph. Someone added for a set time leaves this session by itself when the time is up.",
        }
    )
    NEW_KEYS.update(
        {
            "With",
            "Who's With You",
            "Ask About Sessions Together",
            "When someone logged around the same time as your current session, and nearby if you both logged a place, the Journal asks whether you were together.",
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
            "To change the server, turn off Send & Receive Journal first. Your entries stay.",
            "To change the server, stop sharing with %@ first. Sharing works between people on the same server.",
            "Use the server's name. Piru can't check the certificate of an IP address.",
            "Enter the server's name, like relay.example.org.",
            "Nothing answered at %@. Check the address and that the server is running.",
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
            "This device leaves the journal it shares with your other devices. Its entries stay. To connect it again, choose the same server on them and use a code.",
        }
    )
    NEW_KEYS.update(
        {
            "Avg.",
            "Longest break %@",
            "Apple Health, last %@",
            "How long the breaks between uses run",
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
            "Which days and hours held entries",
            "Which hours of which weekdays",
            "The hours each substance is logged at",
            "When a day with a substance starts and ends",
            "When each substance was in use",
            "How often each substance is logged, over time",
            "The longest stretch of consecutive days",
            "How the mix of classes shifts",
            "Where doses sit on each substance's ladder",
            "The amounts actually taken",
            "How many doses in a day, and the wait between",
            "The most-logged substances and their routes",
            "Which substances share a day",
            "Which of a pair is taken first",
            "How many substances share a day",
            "How long sessions run",
            "Check-in mood and energy by hours in",
            "How heart rate moves after a dose",
            "The tags doses carry",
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
            "Every section the journal can fill",
            "Timing, days in a row, breaks, amounts and food",
            "Combinations, order, length, mood and heart rate",
        }
    )
    NEW_KEYS.update(
        {
            "relativeAmount.form",
            "2 Hours Ago",
            "An Hour Ago",
            "Just Now",
            "Another Time",
            "A Cup",
            "A Drink",
            "A Piru Backup",
            "A little",
            "A bit less",
            "Usual",
            "A bit more",
            "A lot",
            "A day, cigarette by cigarette",
            "A day, cup by cup",
            "A day, in two entries",
            "An evening",
            "An evening, glass by glass",
            "A morning, one tap each",
            "A reminder, if you want one",
            "About %@ %@",
            "of caffeine",
            "of alcohol",
            "Add Another",
            "Add “%@”",
            "All Here",
            "Another File",
            "Choose Another File",
            "Choose the File",
            "Come back and choose the file",
            "Importing…",
            "No entries in that file",
            "Black Tea",
            "Green Tea",
            "Espresso",
            "Latte",
            "Drip Coffee",
            "Spirit",
            "Single",
            "Double",
            "Size",
            "Coffee & Tea",
            "Medication",
            "Hormones",
            "Everything Else",
            "Something Else",
            "Cigarette",
            "Cigarettes",
            "Vape",
            "Joint",
            "Bowl or Bong",
            "Hookah",
            "Log a Cigarette",
            "Log a Vape",
            "Log a Joint",
            "Log a Bowl",
            "Log a Hookah",
            "Log a Cup",
            "Log a Drink",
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
            "From DrugsPRO",
            "From PsyLog",
            "From PsychonautWiki Journal",
            "From Your Other Device",
            "From a File",
            "From a Piru Backup",
            "Every few days",
            "When needed",
            "How Often",
            "Taken At",
            "Remove Time",
            "Example",
            "Example data. Not medical advice.",
            "Export your journal and save the file",
            "Export your journal in DrugsPRO",
            "Save the file",
            "In Piru, open Settings, then Devices & Backup",
            "Open Settings in PsyLog",
            "Open the Journal app, then Settings",
            "Tap Export Data, then Save",
            "Piru reads JSON from the apps in this list",
            "It also reads a spreadsheet saved as CSV",
            "Find a substance",
            "Free. No account. Local storage.",
            "Hide Names in Reminders",
            "Hide Substance Name",
            "Import My Journal",
            "Just Look Around",
            "Open My Journal",
            "Kept as you wrote them",
            "Name on the box",
            "No Reminder",
            "Notifications are off for Piru. You can turn them on in Settings.",
            "Open Piru on your other device",
            "Settings, Devices & Backup, Your Devices shows a code there.",
            "Remind Me %lld Times a Day",
            "Remind Me Once",
            "Remind Me at %@",
            "Remind Me at %@ and %@",
            "Remind Me on Dose Days",
            "Route: %@",
            "Switches between logged routes for this substance",
            "Scan the Box",
            "Set Up %@",
            "Set for tomorrow, once",
            "Show tray",
            "Measure by volume…",
            "Since %@",
            "Still need to log it?",
            "Time for your dose",
            "The only notification Piru sends is the one you set.",
            "Weight",
            "What do you usually log?",
            "Where is your journal?",
            "Which medication?",
            "Which of these?",
            "Which one?",
            "Which strength?",
            "Which supplement?",
            "Yesterday, in one picture",
            "Your Piru backup is in iCloud",
            "^[%lld name](inflect: true) Piru doesn't know",
            "^[%lld note](inflect: true)",
            "Log an Entry",
            "Log %lld Entries",
            "Log for %@",
            "Log %lld Entries for %@",
            "Choose a Strength",
            "Enter the Amount",
            "Log 1 entry",
            "Log 1 drink",
            "Search or scan a box",
            "My Med",
            "Log %lld entries",
            "Log %lld entries for %@",
            # Onboarding unslop pass
            "Stays on this device, with no account.",
            "Skip to Journal",
            "iCloud Backup Found",
            "Sample day in your journal",
            "Which hormone?",
            "Scan Box",
            "Save Without Reminder",
            "Enter Amount",
            "Piru only sends reminders you set.",
            "Time to log %@.",
            "Estimated caffeine",
            "Estimated alcohol",
            "Optional Reminder",
            "Remind Me Tomorrow",
            "Reminder set for tomorrow",
            "Notifications are off. Enable them in Settings.",
            "Review yesterday's log",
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
            "Open Settings ▸ Devices & Backup ▸ Your Devices there to show a code.",
            "End-to-end encrypted",
            "Syncing journal…",
            "Tap here any time to record what you've taken.",
            "Heavy sedation and blackout risk. High doses can suppress breathing and raise aspiration risk.",
            "Heavy sedation and respiratory depression risk. High doses of alcohol and benzodiazepines can suppress breathing and airway reflexes.",
            "Deep sedation and loss of coordination. Heavy doses raise unresponsiveness and aspiration risk.",
            "Compounded sedation and impaired coordination. High doses can slow breathing, especially alongside opioids.",
            "Full",
            "Medical",
            "Catalog Mode",
            "All substances by effect family, with generic names.",
            "Approved medicines and supplements, local brand names first, with recreational and research compounds hidden.",
            "Medical shows approved medicines and supplements with local brand names first, and hides recreational and research compounds from browse and search. Full shows the entire catalog.",
            'No approved medicines or supplements match "%@".',
            "Switch to Full Catalog",
            "Pick all that apply. Stays on this device, with no account.",
            "Which catalog fits best?",
            "Switch anytime in Library or Settings.",
            "Approved medicines and supplements, local brand names first. Hides recreational and research compounds from browse and search.",
            "Every substance by effect family, using generic names. Includes medicines, supplements, and everything else.",
            "Import Existing Journal",
        }
    )
    NEW_KEYS.add("Additional source context")
    # Dose-reference strings are not extracted by Xcode on a CLI-only checkout.
    NEW_KEYS.update(
        {
            "substance.wiki dose references",
            "These references do not set dose prefills, dose classifications or calculations. They are not dosing recommendations.",
            "These dose references have been withdrawn. No bands are shown.",
            "No dose references are available in this release.",
            "These proposed bands are editorial hypotheses. Human observations do not establish population-wide intensity bands or a safe upper limit.",
            "Published units",
            "Material basis",
            "Population and limits",
            "Excluded from calculations by the source.",
            "All evidence and source context",
            "Provisional human reference · editorial hypotheses",
            "Published dose reference",
            "Confidence: %@",
            "Evidence and qualifications",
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
            "Primary source · metadata only",
            "Authoritative reproduction",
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
            "Next 1 day",
            "Next %lld min",
            "Next %lldh",
            "Next %lldh %lldm",
            "Over 1 day",
            "Over %lld min",
            "Over %lldh",
            "Over %lldh %lldm",
            "Last 1 day",
            "Last %lld min",
            "Last %lldh",
            "Last %lldh %lldm",
            "over %@",
            "Not from stock",
            "Keeps this dose out of your tracked inventory.",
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
            "Before your schedule started. Tap any row to log a dose for this day.",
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
    # Shared strings. The export/import round-trip cross-fills only keys Xcode
    # resolves elsewhere, so a string that lives only in this catalog is
    # translated by this pass alone. Same empty insert set as the widget: the
    # build extracts the keys and this pass fills them.
    ACTIVITY_NEW_KEYS: set[str] = set()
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
        },
        "version": "1.0",
    }
    (project_root / "Piru/MechanismOfAction.xcstrings").write_text(
        serialize_catalog(mechanism_catalog), encoding="utf-8"
    )
    print(f"Japanese mechanism strings: {len(JA_MOA)}")
    print(f"Korean mechanism strings: {sum(1 for source in JA_MOA if source in KO_MOA)}")

    # Hand the catalogs back to Xcode to re-collate every key into its
    # canonical order, which stops the IDE from churning the file on the next
    # build. Runs last so the export captures the inserted keys. Skipped if
    # xcodebuild is unavailable (the Python serialization above is still valid,
    # only unsorted).
    print()
    print("--- Canonicalizing key order via Xcode (export/import round-trip) ---")
    if canonicalize_catalogs(project_root / "Piru.xcodeproj"):
        print("Done — catalogs rewritten in Xcode's canonical order.")
