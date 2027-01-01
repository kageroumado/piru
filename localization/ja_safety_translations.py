"""Japanese for the safety prose a substance page shows from the bundled database.

The keys are the texts exactly as the page shows them: a Mix With Care row's title, tag
and first sentence, an off-target warning, a myth, and the water & heat card. Rendered by
`SafetyProse` (Piru/Domain/SafetyProse.swift); a text missing here shows in English.

`python translate_catalog.py` writes them into `Piru/SubstanceSafety.xcstrings`.
"""

# The formatter is off: each translation keeps its own line below the English.
# fmt: off
JA_SAFETY: dict[str, str] = {
    # Mix With Care: titles and tags
    "Other depressants":
    "その他の中枢神経抑制薬",
    "CNS depressants":
    "中枢神経抑制薬",
    "Alcohol & CNS depressants":
    "アルコール・中枢神経抑制薬",
    "Alcohol, opioids & sedatives":
    "アルコール・オピオイド・鎮静薬",
    "Other opioids":
    "その他のオピオイド",
    "Other stimulants":
    "その他の刺激薬",
    "Stimulants":
    "刺激薬",
    "MDMA / empathogens":
    "MDMA・エンパソーゲン",
    "Other serotonin drugs":
    "その他のセロトニン作用薬",
    "Opioids":
    "オピオイド",
    "Gabapentinoids":
    "ガバペンチノイド",
    "Psychedelics":
    "サイケデリック",
    "Beta-blockers":
    "β遮断薬",
    "Benzodiazepines":
    "ベンゾジアゼピン系薬",
    "MAOIs":
    "MAOI",
    "SSRIs":
    "SSRI",
    "SSRIs / SNRIs":
    "SSRI・SNRI",
    "SSRIs & SNRIs":
    "SSRI・SNRI",
    "Erythromycin / clarithromycin":
    "エリスロマイシン・クラリスロマイシン",
    "Serotonergics, tramadol, fentanyl, alcohol, benzodiazepines":
    "セロトニン作用薬、トラマドール、フェンタニル、アルコール、ベンゾジアゼピン系薬",
    "MAOIs / strong serotonergics":
    "MAOI・強いセロトニン作用薬",
    "5-HT3 antagonists":
    "5-HT3拮抗薬",
    "Valproate":
    "バルプロ酸",
    "Moclobemide / other MAOIs":
    "モクロベミド・その他のMAOI",
    "MAOIs / SSRIs":
    "MAOI・SSRI",
    "Any serotonergic agent or sympathomimetic":
    "すべてのセロトニン作用薬・交感神経刺激薬",
    "MAO inhibitors":
    "MAO阻害薬",
    "Other AChE inhibitors":
    "その他のアセチルコリンエステラーゼ阻害薬",
    "QT-prolonging drugs":
    "QT延長を起こす薬",
    "SSRIs / triptans / meperidine":
    "SSRI・トリプタン・メペリジン",
    "Tyramine":
    "チラミン",
    "Tyramine-rich foods":
    "チラミンを多く含む食品",
    "SSRIs / SNRIs / tramadol / meperidine / dextromethorphan":
    "SSRI・SNRI・トラマドール・メペリジン・デキストロメトルファン",
    "SSRIs, SNRIs, tramadol, meperidine, dextromethorphan":
    "SSRI、SNRI、トラマドール、メペリジン、デキストロメトルファン",
    "Sympathomimetics":
    "交感神経刺激薬",
    "Pde5 Inhibitor":
    "PDE5阻害薬",
    "Nitrate":
    "硝酸薬",
    "Blood thinners":
    "抗凝固薬（血液を固まりにくくする薬）",
    "NSAIDs (pain relievers)":
    "NSAID（鎮痛薬）",
    "Antiplatelets":
    "抗血小板薬",
    "Lithium Renal Raiser":
    "腎排泄を妨げてリチウム濃度を上げる薬",
    "Raas Blocker":
    "RAAS阻害薬",
    "Potassium Sparing Or K":
    "カリウム保持性利尿薬・カリウム製剤",
    "Acei":
    "ACE阻害薬",
    "Arb":
    "ARB",
    "Beta Blocker":
    "β遮断薬",
    "Non Dhp Ccb":
    "非ジヒドロピリジン系カルシウム拮抗薬",
    "Migraine triptans":
    "片頭痛薬（トリプタン）",
    "Other anticholinergics":
    "その他の抗コリン薬",
    "Sedatives & opioids":
    "鎮静薬・オピオイド",
    "Seizure Threshold Lowering":
    "けいれん閾値を下げる薬",
    "Sgc Stimulator":
    "sGC刺激薬",
    "Polyvalent Cation":
    "多価の金属イオン",
    "Chelating Antibiotic":
    "キレートを形成する抗菌薬",
    "Benzodiazepine":
    "ベンゾジアゼピン系薬",
    "Ssri":
    "SSRI",
    "Snri":
    "SNRI",
    "Tca":
    "TCA",
    "Psychedelic":
    "サイケデリック",
    "Gabapentinoid":
    "ガバペンチノイド",
    "Antihistamine":
    "抗ヒスタミン薬",
    "Dissociative":
    "解離性薬物",
    "Alpha2agonist":
    "α2作動薬",
    "Betablocker":
    "β遮断薬",
    "Orexinantagonist":
    "オレキシン受容体拮抗薬",
    "Antipsychotic":
    "抗精神病薬",
    "Barbiturate":
    "バルビツール酸系薬",
    "Cannabinoid":
    "カンナビノイド",
    "Nitricoxidedonor":
    "一酸化窒素供与体",
    "Pde5inhibitor":
    "PDE5阻害薬",
    "Amphetamines":
    "アンフェタミン類",
    "Cheese":
    "チーズ",
    "Wine":
    "ワイン",
    "Fermented foods":
    "発酵食品",
    "Fluoroquinolones":
    "フルオロキノロン系抗菌薬",
    "Selegiline >10 mg":
    "セレギリン（10 mg超）",
    "Especially codeine + promethazine 'lean'":
    "特にコデイン＋プロメタジンの「リーン」",
    "Usually uneventful":
    "通常は問題なし",
    "Blunts effects":
    "作用が弱まる",
    "Serotonin toxicity":
    "セロトニン毒性",
    "Blood pressure spike":
    "血圧の急上昇",
    "Seizure risk":
    "けいれん発作のリスク",
    "Dehydration & heat":
    "脱水・体温上昇",
    "Masks sedation":
    "鎮静を隠す",
    "Breathing / sedation":
    "呼吸低下・鎮静",
    "Amplifies unpredictably":
    "予測できない増強",
    "Heart strain":
    "心臓への負担",
    "Masks impairment":
    "酔いを隠す",
    "Additive effects":
    "作用が重なる",
    "Bleeding risk":
    "出血のリスク",
    "Kidney buildup":
    "腎排泄の低下で蓄積",
    "Heavy sedation / confusion":
    "強い鎮静・混乱",
    "Heart rhythm":
    "不整脈",
    "Breathing suppression":
    "呼吸抑制",
    "Heavy sedation":
    "強い鎮静",
    "Massive buildup (fatal cases)":
    "大幅な蓄積（死亡例あり）",
    "Severe reaction":
    "重度の反応",
    "Forms ethylphenidate · masks drink":
    "エチルフェニデートを生成 · 酔いを隠す",
    "Class caution (limited data)":
    "系統としての注意（データは限定的）",
    "Absorption":
    "吸収の低下",
    "Cardiovascular":
    "心血管系",
    "Less effective":
    "効果の低下",
    "Myopathy":
    "ミオパチー",
    "None":
    "なし",
    "Seizure":
    "けいれん発作",
    "Toxicity":
    "毒性",
    "Unstudied dissociative — avoid mixing with CNS depressants, stimulants, or MAOIs.":
    "研究されていない解離性薬物です。中枢神経抑制薬、刺激薬、MAOIとの併用は避けてください。",
    # Mix With Care: first sentences
    "Both slow your breathing, by different routes, and the pairing causes a large share of opioid deaths.":
    "どちらも異なる仕組みで呼吸を遅くするため、この組み合わせはオピオイドによる死亡の大きな割合を占めています。",
    "Two nervous-system depressants stacking without warning: blackouts, deep sedation, stopped breathing at doses that would be fine apart.":
    "2つの中枢神経抑制薬の作用が前触れなく重なり、単独なら問題のない用量でも、記憶の欠落、深い鎮静、呼吸停止が起こります。",
    "Gabapentin and pregabalin add their own sedation and slowed breathing.":
    "ガバペンチンとプレガバリンは、それ自体の鎮静と呼吸の低下を上乗せします。",
    "Sleep aids, sedating antihistamines, other benzos: all of it stacks, and alprazolam blurs the memory of redosing.":
    "睡眠薬、鎮静性の抗ヒスタミン薬、他のベンゾジアゼピン系薬は、すべて作用が重なります。さらに、アルプラゾラムは追加で摂取した記憶をあいまいにします。",
    "Amphetamine floods norepinephrine and dopamine; an MAOI removes the main way to clear them.":
    "アンフェタミンはノルアドレナリンとドパミンを大量に放出させ、MAOIはそれらを除去する主な経路を断ちます。",
    "The stimulant hides how drunk and how tired you are, so both get redosed too far.":
    "刺激薬は酔いと疲れの程度を隠すため、どちらも追加で摂取しすぎてしまいます。",
    "Cocaine, MDMA, heavy caffeine: heart rate and blood pressure add together.":
    "コカイン、MDMA、大量のカフェインとの併用では、心拍数と血圧への作用が重なります。",
    "Common and usually uneventful, since amphetamine releases little serotonin.":
    "よくある組み合わせで、アンフェタミンはセロトニンをほとんど放出させないため、通常は問題が起こりません。",
    "Adds heart rate and jitter, not function.":
    "心拍数と神経の高ぶりが増すだけで、能力は上がりません。",
    "Caffeine makes you feel less drunk without being less drunk (the 'wide-awake drunk' effect).":
    "カフェインは、実際の酔いを軽くすることなく、酔いの感覚だけを弱めます（いわゆる「目の冴えた酔っぱらい」の状態）。",
    "Alcohol, benzodiazepines, opioids: sedation adds up.":
    "アルコール、ベンゾジアゼピン系薬、オピオイドとの併用では、鎮静作用が重なります。",
    "Cannabis reliably strengthens LSD and psilocybin, and a normal dose mid-trip can restart the peak.":
    "大麻はLSDやシロシビンの作用を確実に強めます。トリップの途中では、普段どおりの量でもピークが再び始まることがあります。",
    "An MAOI leaves cocaine's catecholamine surge nowhere to go.":
    "MAOIがあると、コカインによって急増したカテコールアミンの行き場がなくなります。",
    "Your liver combines the two into **cocaethylene**, a longer-lasting stimulant that strains the heart more than cocaine alone.":
    "肝臓では、この2つから**コカエチレン**が作られます。これはコカイン単独よりも作用が長く、心臓への負担も大きい刺激物質です。",
    "Not the danger it's rumored to be.":
    "うわさされているほど危険ではありません。",
    "The most common factor in GHB emergencies.":
    "GHBによる救急搬送で最も多くみられる要因です。",
    "Two separate brakes on breathing, pressed at once.":
    "呼吸に対する2つの別々のブレーキが、同時にかかります。",
    "Deep sedation and slowed breathing on top of GHB's steep curve, with no way to titrate.":
    "用量に対して作用が急激に強まるGHBに、深い鎮静と呼吸の低下が加わり、用量を調整する余地がありません。",
    "Gabapentinoids, sedating antihistamines, sleep aids: anything sedating narrows GHB's already-thin margin.":
    "ガバペンチノイド、鎮静性の抗ヒスタミン薬、睡眠薬など、鎮静作用のあるものはすべて、もともと狭いGHBの安全域をさらに狭めます。",
    "Sedation and slowed breathing add up, and ketamine's dissociation hides both.":
    "鎮静と呼吸の低下が重なり、ケタミンの解離作用がその両方を隠します。",
    "A stimulant hides ketamine's sedation, so a heavy dose can feel manageable until the stimulant fades first and the full dose lands at once.":
    "刺激薬はケタミンの鎮静を隠すため、高用量でも平気だと感じることがありますが、刺激薬の作用が先に切れると、ケタミンの作用が一度に現れます。",
    "A well-documented seizure trigger: reports of seizures and blackouts on lithium are consistent enough to take seriously.":
    "けいれん発作の引き金としてよく知られています。リチウム使用中の発作や意識消失の報告は一貫しており、深刻に受け止めるべきです。",
    "Strengthens the trip unpredictably.":
    "トリップを予測できない形で強めます。",
    "Long-term SSRI use tends to weaken or shorten the LSD experience.":
    "SSRIを長期間使用していると、LSDの体験が弱まったり短くなったりする傾向があります。",
    "Life-threatening serotonin toxicity.":
    "生命を脅かすセロトニン毒性が起こります。",
    "Adds dehydration and a rougher comedown.":
    "脱水が加わり、作用が切れたあとの不調もつらくなります。",
    "Usually just weakens MDMA: the SSRI blocks the serotonin transporter, so less is released.":
    "通常はMDMAの作用が弱まるだけです。SSRIがセロトニントランスポーターを遮断するため、セロトニンの放出が減ります。",
    "An MAOI removes the main way your body clears released monoamines, so blood pressure can spike into a crisis.":
    "MAOIは、放出されたモノアミンを体が除去する主な経路を断つため、血圧が危険な水準まで急上昇することがあります。",
    "The stimulant hides how drunk you are, so alcohol gets redosed too far, and meth's long duration outlasts most drinking.":
    "刺激薬が酔いの程度を隠すため、アルコールを追加で飲みすぎてしまいます。また、メタンフェタミンの作用は、多くの場合、飲酒が終わったあとも長く続きます。",
    "Cocaine, MDMA, more amphetamine: heart rate and blood pressure add together, and meth already sits near the top.":
    "コカイン、MDMA、他のアンフェタミン類との併用では、心拍数と血圧への作用が重なります。メタンフェタミンは、単独でもすでに上限に近い水準です。",
    "The stimulant hides opioid drowsiness, the usual warning of too much, so a heavy opioid dose can feel manageable until the meth wears off first.":
    "刺激薬は、過量の警告となるオピオイドの眠気を隠すため、高用量のオピオイドでも平気だと感じることがあります。しかし、メタンフェタミンの作用が先に切れると、そうではなくなります。",
    "Slowed breathing adds up, and alcohol blunts the reflex that would wake you when breathing drops.":
    "呼吸の低下が重なり、さらにアルコールは、呼吸が弱まったときに目を覚まさせる反射を鈍らせます。",
    "Opioid–MAOI reactions range from serotonin toxicity to unpredictable sedation and blood-pressure swings.":
    "オピオイドとMAOIの反応は、セロトニン毒性から、予測できない鎮静や血圧の変動まで多岐にわたります。",
    "Gabapentin and pregabalin add their own slowed breathing, a pairing rising in overdose data because each half seems mild alone.":
    "ガバペンチンとプレガバリンは、それ自体の呼吸の低下を上乗せします。それぞれ単独では穏やかに思えるため、この組み合わせは過剰摂取のデータで増加しています。",
    "Same receptor, different names: doses stack directly.":
    "名前が違っても受容体は同じで、用量がそのまま積み重なります。",
    "Long-term SSRI use tends to weaken or shorten the psilocybin experience.":
    "SSRIを長期間使用していると、シロシビンの体験が弱まったり短くなったりする傾向があります。",
    "FDA label caps simvastatin at 20 mg/day with amiodarone due to elevated myopathy/rhabdomyolysis risk.":
    "ミオパチーや横紋筋融解症のリスクが高まるため、FDAの添付文書では、アミオダロン併用時のシンバスタチンの上限を1日20 mgとしています。",
    "FDA Boxed/Label Warning: omeprazole inhibits CYP2C19 bioactivation of clopidogrel; prefer pantoprazole.":
    "FDAの枠組み警告・添付文書の警告：オメプラゾールはCYP2C19によるクロピドグレルの活性化を阻害します。パントプラゾールが推奨されます。",
    "FDA Label Warning: esomeprazole inhibits CYP2C19 bioactivation of clopidogrel; prefer pantoprazole.":
    "FDAの添付文書の警告：エソメプラゾールはCYP2C19によるクロピドグレルの活性化を阻害します。パントプラゾールが推奨されます。",
    "FDA-preferred PPI with minimal CYP2C19 inhibition on clopidogrel.":
    "FDAが推奨するPPIで、クロピドグレルに関わるCYP2C19をほとんど阻害しません。",
    "Xanthine oxidase inhibition causes severe, potentially fatal myelosuppression unless azathioprine is cut by 67-75%.":
    "キサンチンオキシダーゼの阻害により、アザチオプリンを67〜75%減量しない限り、死に至るおそれのある重度の骨髄抑制が起こります。",
    "NSAIDs reduce renal clearance of methotrexate, risking severe hematologic and GI toxicity.":
    "NSAIDはメトトレキサートの腎クリアランスを低下させ、重度の血液毒性や消化管毒性を招くおそれがあります。",
    "NSAIDs reduce renal clearance of methotrexate, risking severe toxicity.":
    "NSAIDはメトトレキサートの腎クリアランスを低下させ、重度の毒性を招くおそれがあります。",
    "FDA/SmPC warning: disulfiram-like flushing, nausea, vomiting, and tachycardia during and 48-72h after metronidazole.":
    "FDA・SmPCの警告：メトロニダゾールの使用中と使用後48〜72時間は、ジスルフィラム様の反応（紅潮、吐き気、嘔吐、頻脈）が起こることがあります。",
    "Calcium binds levothyroxine in the gut; separate doses by at least 4 hours.":
    "カルシウムは腸内でレボチロキシンと結合します。少なくとも4時間の間隔を空けてください。",
    "Additive alpha-blocker + PDE5i vasodilation can cause symptomatic orthostatic hypotension.":
    "α遮断薬とPDE5阻害薬の血管拡張作用が重なり、症状を伴う起立性低血圧が起こることがあります。",
    "Doxycycline FDA labels name aluminum, calcium, magnesium, and iron antacids/preparations for chelation but do not list zinc as a clinically significant chelation restriction.":
    "ドキシサイクリンのFDA添付文書では、キレート形成に関してアルミニウム、カルシウム、マグネシウム、鉄を含む制酸薬・製剤が挙げられていますが、亜鉛は臨床的に重要な制限の対象として記載されていません。",
    "AUC increased >20×; contraindicated combination":
    "AUCが20倍超に上昇します。併用は禁忌です。",
    "AUC ~4×, contraindicated":
    "AUCが約4倍になります。禁忌です。",
    "Most kratom-related fatalities involve polypharmacy.":
    "クラトムに関連する死亡のほとんどは、複数の薬物の併用によるものです。",
    "Hypertensive crisis with MAOIs (contraindicated).":
    "MAOIとの併用で高血圧クリーゼが起こります（禁忌）。",
    "Profound hypotension/syncope reported: CONTRAINDICATED.":
    "著しい低血圧と失神が報告されています。禁忌です。",
    "Synergistic respiratory depression; the 'purple drank' / 'lean' (promethazine-codeine syrup) culture is associated with multiple fatalities largely from respiratory arrest.":
    "呼吸抑制が相乗的に強まります。「パープルドランク」や「リーン」（プロメタジンとコデインのシロップ）をめぐる文化では多数の死亡例があり、その多くは呼吸停止によるものです。",
    "Markedly elevated GHB AUC and prolonged half-life; contraindicated with Xyrem.":
    "GHBのAUCが著しく上昇し、半減期も延びます。Xyremとの併用は禁忌です。",
    "Serotonin syndrome risk; contraindicated.":
    "セロトニン症候群のリスクがあります。禁忌です。",
    "Tizanidine AUC +33x, severe hypotension and sedation; FDA-contraindicated.":
    "チザニジンのAUCが33倍に上昇し、重度の低血圧と鎮静が起こります。FDAで禁忌とされています。",
    "Tizanidine AUC increased 10-fold (range 6-24x) and Cmax 7-fold; markedly potentiated hypotension (systolic -35 vs -15 mm Hg) and sedation.":
    "チザニジンのAUCが10倍（範囲6〜24倍）、Cmaxが7倍に上昇し、低血圧（収縮期血圧の低下が15 mmHgに対して35 mmHg）と鎮静が著しく強まりました。",
    "Massive AUC increase reported in case reports; fatalities documented in HIV patients combining MDMA with protease inhibitors.":
    "症例報告でAUCの大幅な上昇が報告されています。HIV患者がMDMAとプロテアーゼ阻害薬を併用した死亡例も記録されています。",
    "Severe risk: massive 5-HT accumulation → serotonin syndrome, hyperthermia, fatality.":
    "重大なリスク：セロトニンが大量に蓄積し、セロトニン症候群、高体温、死亡につながります。",
    "Contraindicated: serotonin syndrome risk identical to MDMA.":
    "禁忌：セロトニン症候群のリスクはMDMAと同じです。",
    "Serotonin syndrome risk: multiple fatalities reported from MDAI + serotonergic combinations.":
    "セロトニン症候群のリスク：MDAIとセロトニン作用薬の併用による死亡例が複数報告されています。",
    "Serotonin syndrome: multiple fatalities documented in 5-APB users with concurrent serotonergic agents.":
    "セロトニン症候群：セロトニン作用薬を併用した5-APB使用者の死亡例が複数記録されています。",
    "Lethal serotonin syndrome: multiple confirmed fatalities.":
    "致死的なセロトニン症候群：死亡例が複数確認されています。",
    "Fatal in combination: four UK deaths reported with 5-IT at 0.4-1.2 mg/L femoral blood, three of them alongside other serotonergic drugs (MDMA, methylone, 6-APB, MDA, BZP) and attributed to the combined 'cocktail effect'.":
    "併用により死亡例があります。英国では、大腿静脈血中の5-IT濃度が0.4〜1.2 mg/Lだった死亡例が4件報告されています。そのうち3件では他のセロトニン作用薬（MDMA、メチロン、6-APB、MDA、BZP）も併用されており、複合的な「カクテル効果」によるものとされました。",
    "Fatal serotonin syndrome: multiple deaths reported in 2003-2004 US cluster.":
    "致死的なセロトニン症候群：2003〜2004年に米国で集中的に発生した事例で、複数の死亡が報告されています。",
    "Contraindicated: risk of hypertensive crisis and opioid potentiation":
    "禁忌：高血圧クリーゼとオピオイドの作用増強のリスクがあります。",
    "Bradycardia, nausea, cholinergic crisis at supratherapeutic combined exposure":
    "治療域を超える量の併用により、徐脈、吐き気、コリン作動性クリーゼが起こります。",
    "Severe serotonin syndrome and hyperpyrexia; contraindicated combination.":
    "重度のセロトニン症候群と異常高熱が起こります。併用は禁忌です。",
    "Severe QTc prolongation, torsades risk: absolutely contraindicated combinations.":
    "重度のQTc延長とトルサード・ド・ポワントのリスクがあります。併用は絶対禁忌です。",
    "Tizanidine AUC ↑ 33×, Cmax ↑ 12×; severe hypotension/sedation.":
    "チザニジンのAUCが33倍、Cmaxが12倍に上昇し、重度の低血圧と鎮静が起こります。",
    "Serotonin syndrome risk: combinations contraindicated despite reversibility.":
    "セロトニン症候群のリスク：可逆的な阻害薬であっても、併用は禁忌です。",
    "Hypertensive crisis. 'Cheese reaction': defining safety issue.":
    "高血圧クリーゼ。「チーズ反応」と呼ばれ、安全性における最大の問題です。",
    "Serotonin syndrome; contraindicated.":
    "セロトニン症候群が起こります。禁忌です。",
    "Severe hypertension. Contraindicated.":
    "重度の高血圧が起こります。禁忌です。",
    "Hypertensive crisis: classic 'cheese reaction'.":
    "高血圧クリーゼ：典型的な「チーズ反応」です。",
    "Contraindicated; 2-5 week washout required.":
    "禁忌です。2〜5週間の休薬期間が必要です。",
    "Potentiation; risk of hypertensive crisis and serotonin toxicity":
    "作用が強まり、高血圧クリーゼとセロトニン毒性のリスクがあります。",
    "Potentially fatal: washout 5 weeks recommended for fluoxetine":
    "死に至るおそれがあります。フルオキセチンでは5週間の休薬期間が推奨されます。",
    "Hypertensive crisis risk lower than irreversible MAOIs due to RIMA character, but cautious avoidance still wise":
    "可逆的なMAO-A阻害薬（RIMA）であるため、高血圧クリーゼのリスクは不可逆的なMAOIより低いものの、念のため避けるのが賢明です。",
    "N-desmethyl metabolite AUC 1.5–3×: coadmin contraindicated":
    "N-脱メチル代謝物のAUCが1.5〜3倍になります。併用は禁忌です。",
    "Hypertensive crisis, hyperthermia, fatal serotonin syndrome: absolute contraindication":
    "高血圧クリーゼ、高体温、致死的なセロトニン症候群：絶対禁忌です。",
    "Hypertensive crisis: contraindicated":
    "高血圧クリーゼ：禁忌です。",
    "Severe, potentially fatal hypotension from synergistic cGMP vasodilation (FDA Contraindication).":
    "cGMPを介した血管拡張が相乗的に強まり、死に至るおそれのある重度の低血圧が起こります（FDAで禁忌）。",
    "High risk of major gastrointestinal and systemic bleeding when combining anticoagulants with NSAIDs.":
    "抗凝固薬とNSAIDの併用では、消化管や全身の重大な出血のリスクが高くなります。",
    "Substantially increased risk of major bleeding with combined anticoagulant and antiplatelet therapy.":
    "抗凝固薬と抗血小板薬の併用では、重大な出血のリスクが大幅に高まります。",
    "Increased risk of upper gastrointestinal bleeding; SSRIs/SNRIs impair platelet aggregation.":
    "上部消化管出血のリスクが高まります。SSRI・SNRIは血小板の凝集を妨げます。",
    "Modestly increased bleeding risk when combining SSRIs/SNRIs with antiplatelet agents.":
    "SSRI・SNRIと抗血小板薬の併用では、出血のリスクがやや高まります。",
    "Additive QTc prolongation with high risk of Torsades de Pointes arrhythmia.":
    "QTc延長が相加的に強まり、トルサード・ド・ポワント（不整脈）のリスクが高くなります。",
    "Additive QTc prolongation; avoid combining or monitor ECG and electrolytes.":
    "QTc延長が相加的に強まります。併用を避けるか、心電図と電解質を確認してください。",
    "Reduced renal clearance raises serum lithium into the toxic range (monitor levels closely or avoid).":
    "腎クリアランスの低下により、血清リチウム濃度が中毒域まで上昇します（濃度を注意深く確認するか、併用を避けてください）。",
    "Risk of clinically significant hyperkalemia; monitor serum potassium and renal function.":
    "臨床的に重要な高カリウム血症のリスクがあります。血清カリウムと腎機能を確認してください。",
    "Dual RAAS blockade increases risks of hypotension, hyperkalemia, and acute kidney injury.":
    "RAASを二重に遮断すると、低血圧、高カリウム血症、急性腎障害のリスクが高まります。",
    "Additive AV-nodal suppression risks severe bradycardia, heart block, and hypotension.":
    "房室結節の抑制が相加的に強まり、重度の徐脈、心ブロック、低血圧のリスクがあります。",
    "Risk of serotonin toxicity and elevated triptan exposure with MAO inhibitors.":
    "MAO阻害薬との併用では、セロトニン毒性と、トリプタンの血中曝露量の上昇のリスクがあります。",
    "Life-threatening serotonin syndrome risk (FDA Contraindication).":
    "生命を脅かすセロトニン症候群のリスクがあります（FDAで禁忌）。",
    "Low-frequency serotonin syndrome warning; monitor for tremor, agitation, or autonomic symptoms.":
    "頻度は低いものの、セロトニン症候群への警告があります。震え、興奮、自律神経症状に注意してください。",
    "Additive serotonergic activity increases serotonin syndrome risk.":
    "セロトニン作用が相加的に強まり、セロトニン症候群のリスクが高まります。",
    "High cumulative anticholinergic burden (delirium, confusion, urinary retention, tachycardia).":
    "抗コリン作用の総負荷が高くなります（せん妄、混乱、尿閉、頻脈）。",
    "Additive lowering of seizure threshold; avoid combining high-risk agents.":
    "けいれん閾値の低下が相加的に強まります。リスクの高い薬どうしの併用は避けてください。",
    "Severe, potentially fatal hypotension from synergistic soluble guanylate cyclase / cGMP vasodilation (FDA Contraindication for riociguat and vericiguat with nitrates or nitric oxide donors).":
    "可溶性グアニル酸シクラーゼとcGMPを介した血管拡張が相乗的に強まり、死に至るおそれのある重度の低血圧が起こります（リオシグアトおよびベルイシグアトと、硝酸薬または一酸化窒素供与体との併用はFDAで禁忌）。",
    "Severe hypotension from additive cGMP accumulation (FDA Contraindication for riociguat with PDE5 inhibitors; avoid concomitant vericiguat + PDE5 inhibitors).":
    "cGMPの蓄積が相加的に強まり、重度の低血圧が起こります（リオシグアトとPDE5阻害薬の併用はFDAで禁忌。ベルイシグアトとPDE5阻害薬の併用も避けてください）。",
    "Polyvalent metal cations (zinc, calcium, magnesium, iron, aluminum) chelate fluoroquinolones, tetracyclines, and penicillamine in the gut and substantially reduce absorption; separate doses by at least 2 to 6 hours per the antibiotic label.":
    "多価の金属イオン（亜鉛、カルシウム、マグネシウム、鉄、アルミニウム）は、腸内でフルオロキノロン系、テトラサイクリン系、ペニシラミンとキレートを形成し、吸収を大幅に低下させます。抗菌薬の添付文書に従い、少なくとも2〜6時間の間隔を空けてください。",
    # Mix With Care: first sentences of the class rules, as InteractionRuleCopy words them
    "Combined respiratory depression.":
    "呼吸抑制が重なります。",
    "Severe respiratory depression.":
    "重度の呼吸抑制が起こることがあります。",
    "Respiratory depression and CNS shutdown.":
    "呼吸抑制や中枢神経機能の停止が起こることがあります。",
    "Risk of fatal serotonin syndrome.":
    "命に関わるセロトニン症候群のリスクがあります。",
    "Serotonin syndrome, potentially fatal.":
    "セロトニン症候群が起こり、命に関わるおそれがあります。",
    "Risk of serotonin syndrome and hypertensive crisis.":
    "セロトニン症候群や高血圧クリーゼのリスクがあります。",
    "Hypertensive crisis. A potentially fatal spike in blood pressure.":
    "高血圧クリーゼです。命に関わるおそれのある血圧の急上昇が起こります。",
    "Risk of serotonin syndrome, especially with meperidine/pethidine, tramadol, and tapentadol.":
    "セロトニン症候群のリスクがあります。特にメペリジン／ペチジン、トラマドール、タペンタドールとの併用で注意が必要です。",
    "In 62 reports of this combination, 47% described a seizure and 39% involved medical attention, compared with 0 of 34 reports for lamotrigine.":
    "この併用に関する62件の報告のうち、47%でけいれん発作が、39%で医療機関の受診が報告されています。",
    "Respiratory depression and loss of consciousness.":
    "呼吸抑制や意識喪失が起こることがあります。",
    "Heavy sedation and blackout risk.":
    "強い眠気や記憶の抜けが起こるおそれがあります。",
    "Enhanced respiratory depression.":
    "呼吸抑制が強まります。",
    "Stacking opioids is unpredictable.":
    "オピオイドを重ねて使うと、効き方を予測しにくくなります。",
    "Additive CNS and respiratory depression.":
    "中枢神経と呼吸の抑制が相加的に強まります。",
    "Stimulants mask overdose signs.":
    "刺激薬は過剰摂取の兆候を隠します。",
    "Risk of respiratory depression, aspiration, and loss of consciousness.":
    "呼吸抑制、誤嚥、意識喪失のリスクがあります。",
    "Compounded sedation and impaired coordination.":
    "眠気とふらつきが重なります。",
    "Serotonin syndrome risk. These drugs add serotonin on top of an empathogen's surge. Some (tramadol, meperidine) can also trigger seizures.":
    "セロトニン症候群のリスクがあります。これらの薬は、エンパソーゲンによるセロトニンの急増にさらにセロトニンを上乗せします。一部（トラマドール、メペリジン）はけいれんを誘発することもあります。",
    "Heavy sedation with dangerously slow heart rate and breathing.":
    "強い鎮静とともに、心拍数や呼吸が危険なほど遅くなります。",
    "Additive sedation and further drops in blood pressure.":
    "鎮静が重なり、血圧がさらに下がります。",
    "Large reviews do not support the traditional contraindication for this pairing.":
    "昔からの「併用してはいけない」という警告には、ほとんど根拠がありません。",
    "Both can lower blood pressure and add to dizziness.":
    "どちらも血圧を下げ、めまいを悪化させることがあります。",
    "Added drowsiness and next-day grogginess, with more fall and coordination risk.":
    "眠気や翌日のぼんやり感が強まり、転倒や協調運動障害のリスクが高まります。",
    "Alcohol compounds psychomotor and memory impairment with dual orexin receptor antagonists (and raises lemborexant blood levels), increasing next-day drowsiness and unsteadiness.":
    "アルコールは睡眠薬による精神運動機能と記憶の低下をさらに強めます（また、レンボレキサントの血中濃度を上げます）。",
    "Respiratory depression risk.":
    "呼吸抑制のリスクがあります。",
    "Combined respiratory depression with no ceiling.":
    "呼吸抑制が重なり、その作用に上限がありません。",
    "Life-threatening respiratory depression.":
    "生命を脅かす呼吸抑制のおそれがあります。",
    "Life-threatening respiratory depression and loss of consciousness.":
    "命に関わる呼吸抑制と意識消失が起こります。",
    "Additive depression with no ceiling, and the margin between a sedating dose and a fatal dose is already narrow.":
    "用量を重ねても頭打ちにならずに作用が強まり、鎮静量と致死量の差はもともと小さいです。",
    "Cardiovascular strain. Combined stimulants raise heart rate and blood pressure.":
    "心血管系への負担があります。刺激薬を併用すると、心拍数と血圧が上がります。",
    "Increased anxiety and vasoconstriction.":
    "不安が強まり、血管収縮が起こります。",
    "Increased heart rate and blood pressure: cardiovascular strain.":
    "心拍数と血圧が上昇し、心血管系に負担がかかります。",
    "Stimulants mask alcohol impairment, so it is easy to drink too much.":
    "刺激薬はアルコールによる酔いを感じにくくするため、飲みすぎやすくなります。",
    "Compounded drowsiness and impaired coordination.":
    "眠気が重なり、協調運動が損なわれます。",
    "Additive CNS depression. More sedation and impairment.":
    "中枢神経抑制が相加的に強まります。鎮静と機能低下が強まります。",
    "MDMA releases large amounts of serotonin and lithium adds serotonergic load, making serotonin syndrome the primary risk.":
    "MDMAはセロトニンを大量に放出し、リチウムがそれに加わるため、主なリスクはセロトニン症候群です。",
    "Some combinations increase serotonin or seizure risk.":
    "組み合わせによっては、セロトニン症候群やけいれんのリスクが高まります。",
    "Cardiovascular strain and serotonin risk.":
    "心血管系への負担とセロトニン関連のリスクがあります。",
    "Additive CNS depression. Sedation and respiratory depression risk may rise.":
    "中枢神経抑制が相加的に強まります。鎮静と呼吸抑制のリスクが高まる可能性があります。",
    "Additive impairment. More dizziness, drowsiness, and slower reactions.":
    "機能低下が相加的に強まります。めまい、眠気、反応の遅れが強まります。",
    "Draft beer can spike blood pressure.":
    "樽から注ぐビールで血圧が急上昇することがあります。",
    "Sertraline and escitalopram showed no added impairment in trials.":
    "試験では、セルトラリンとエスシタロプラムによる機能低下の上乗せは見られませんでした。",
    "Additive increases in heart rate and blood pressure.":
    "心拍数と血圧への作用が重なります。",
    "Seizure risk at heavy doses.":
    "高用量ではけいれん発作のリスクがあります。",
    "Serotonin syndrome risk. A serotonin-raising drug stacked with a stimulant; the amphetamine label warns about this pairing.":
    "セロトニン症候群のリスクがあります。セロトニンを増やす薬と精神刺激薬の併用です。アンフェタミンの添付文書には、この組み合わせについての警告があります。",
    "Sudden unconsciousness and slowed breathing.":
    "急に意識を失ったり、呼吸が遅くなったりするおそれがあります。",
    "Severe drop in blood pressure.":
    "血圧が大きく下がるおそれがあります。",
    "Risk of serotonin syndrome and elevated blood pressure.":
    "セロトニン症候群と血圧上昇のリスクがあります。",
    "Trials found no added motor or cognitive impairment with alcohol.":
    "試験ではアルコール併用による運動機能や認知機能の追加低下は認められませんでした。",
    # Off-target warnings
    "Cardiotoxicity / valvulopathy potential; multiple NBOMe deaths reported":
    "心毒性や心臓弁膜症の可能性があります。NBOMeによる死亡例が複数報告されています。",
    "Even more potent 5-HT2B agonism than 5-APB.":
    "5-HT2B作動作用は、5-APBよりもさらに強力です。",
    "Inherits 5-HT2B agonism of 5-APB scaffold.":
    "5-APB骨格の5-HT2B作動作用を受け継いでいます。",
    "Inherits 5-HT2B agonism.":
    "5-HT2B作動作用を受け継いでいます。",
    "Potent 5-HT2B agonist.":
    "強力な5-HT2B作動薬です。",
    "Potent full agonist at nM concentrations: substantial cardiac valvulopathy risk. Fenfluramine-class flag.":
    "nM濃度で作用する強力な完全作動薬で、心臓弁膜症のリスクが相当にあります。フェンフルラミンと同種の警告対象です。",
    "Sub-nanomolar 5-HT2B: valvulopathy with chronic use":
    "5-HT2Bにサブナノモル濃度で作用し、長期使用で弁膜症が起こります。",
    "Subnanomolar 5-HT2B affinity → cardiac valvulopathy concern with repeated use":
    "5-HT2Bへの親和性がサブナノモル級のため、繰り返しの使用では心臓弁膜症の懸念があります。",
    "5-HT2B (indirect via SERT release)":
    "5-HT2B（SERTからの放出を介した間接作用）",
    "Primary pulmonary hypertension: caused European PPH epidemic 1965–1972 (582 cases), withdrawn":
    "原発性肺高血圧症：1965〜1972年に欧州で流行（582例）を引き起こし、市場から回収されました。",
    "5-HT2B (via norfenfluramine)":
    "5-HT2B（ノルフェンフルラミンを介する）",
    "Cardiac valvulopathy and primary pulmonary hypertension on chronic dosing: basis for 1997 market withdrawal":
    "長期投与で心臓弁膜症と原発性肺高血圧症が起こり、1997年に市場から回収される根拠となりました。",
    "Valvulopathy 30%, PPH 23-fold relative risk: basis for 1997 withdrawal":
    "弁膜症が30%、原発性肺高血圧症の相対リスクが23倍で、1997年の回収の根拠となりました。",
    "Vomiting, nausea, severe somatic discomfort":
    "嘔吐、吐き気、重度の身体的不快感",
    "Bladder damage (heavy use)":
    "膀胱障害（多量・長期使用）",
    "Ulcerative cystitis in chronic high-dose users (>1 g/day); norketamine implicated as direct urothelial toxin":
    "長期にわたる高用量使用者（1日1 g超）に潰瘍性膀胱炎が起こります。尿路上皮を直接傷害する物質として、ノルケタミンの関与が示唆されています。",
    "GI motility / cardiovascular":
    "消化管運動・心血管系",
    "Phase 3 in Alzheimer disease was halted in 2015 due to rare but severe GI AEs (gut motility, intussusception in animal toxicology); cognitive impairment in schizophrenia Phase 3 failed primary endpoint.":
    "アルツハイマー病の第3相試験は、まれながら重度の消化管有害事象（消化管運動の障害。動物の毒性試験では腸重積）のため、2015年に中止されました。統合失調症の認知機能障害を対象とした第3相試験は、主要評価項目を達成できませんでした。",
    "HGF/c-Met → mitogenic effects on tumors":
    "HGF/c-Met → 腫瘍への増殖促進作用",
    "Theoretical oncogenic risk: HGF/c-Met signaling drives many cancers (hepatocellular, gastric, lung). Chronic supraphysiological activation is plausibly procarcinogenic. NO long-term human safety data.":
    "理論上の発がんリスク：HGF/c-Metシグナルは多くのがん（肝細胞がん、胃がん、肺がん）を促進します。生理的な水準を超える長期の活性化は、発がんを促す可能性があります。ヒトでの長期安全性データはありません。",
    "M3 (pancreatic)":
    "M3（膵臓）",
    "Insulin secretion impairment → type 2 diabetes (independent of weight gain).":
    "インスリン分泌が障害され、2型糖尿病につながります（体重増加とは無関係）。",
    "Adds to serotonin syndrome risk when combined with SERT release":
    "SERTからの放出と組み合わさると、セロトニン症候群のリスクを高めます。",
    "Built-in MAO-A inhibition while releasing 5-HT: fatal interaction with own pharmacology and any other serotonergic input.":
    "セロトニンを放出させながら、自らMAO-Aも阻害します。それ自体の薬理作用どうしが致命的に作用し合い、他のセロトニン作用薬との併用も命に関わります。",
    "Lethal serotonin syndrome with hyperthermia and delayed onset":
    "高体温を伴い、遅れて発症する致死的なセロトニン症候群",
    "Serotonin syndrome risk":
    "セロトニン症候群のリスク",
    "Severe serotonin syndrome + hyperthermia; multiple deaths attributed to 4-MTA + co-ingestion with serotonergics":
    "重度のセロトニン症候群と高体温が起こります。4-MTAとセロトニン作用薬の同時摂取による死亡例が複数あります。",
    "Manganese (synthesis contaminant)":
    "マンガン（合成時の混入物）",
    "Street methcathinone from KMnO4-mediated synthesis is contaminated with Mn²⁺, causing irreversible extrapyramidal syndrome (manganese parkinsonism) in chronic users":
    "過マンガン酸カリウムを用いて合成された密売品のメトカチノンにはMn²⁺が混入しており、長期使用者に不可逆的な錐体外路症候群（マンガン性パーキンソニズム）を引き起こします。",
    "Mitochondrial/oxidative stress":
    "ミトコンドリア障害・酸化ストレス",
    "SH-SY5Y cytotoxicity with delayed onset (>24h incubation), suggesting indirect mechanism not mediated by transporter binding":
    "SH-SY5Y細胞への毒性が遅れて現れる（培養24時間超）ことから、トランスポーターへの結合を介さない間接的な機序が示唆されます。",
    "Mitochondrial/oxidative stress (SH-SY5Y)":
    "ミトコンドリア障害・酸化ストレス（SH-SY5Y）",
    "4-CMC produces more cytotoxicity than 4-MMC in SH-SY5Y neuroblastoma; oxidative-stress mechanism distinct from classical 5-HT terminal damage but raises long-term neurotoxicity concern":
    "SH-SY5Y神経芽腫細胞では、4-CMCは4-MMCよりも強い細胞毒性を示します。この酸化ストレスの機序は、典型的なセロトニン神経終末の損傷とは異なりますが、長期的な神経毒性への懸念を高めます。",
    "Na+ channels (membrane-stabilizing at high conc)":
    "Na⁺チャネル（高濃度で膜安定化作用）",
    "Overdose: QRS widening, bradyarrhythmia, hypoglycaemia, seizures.":
    "過剰摂取：QRS幅の延長、徐脈性不整脈、低血糖、けいれん発作。",
    "Nav1.5 (cardiac sodium channel)":
    "Nav1.5（心筋ナトリウムチャネル）",
    "Use-dependent Na block; QRS widening, arrhythmia, sudden cardiac death; treatment of cocaine wide-QRS is sodium bicarbonate":
    "使用依存的なNa遮断により、QRS幅の延長、不整脈、心臓突然死が起こります。コカインによるQRS幅の延長は、炭酸水素ナトリウムで治療します。",
    "PRIS: propofol infusion syndrome (mitochondrial fatty acid oxidation impairment)":
    "PRIS：プロポフォール注入症候群（ミトコンドリアの脂肪酸酸化の障害）",
    "Lactic acidosis, rhabdomyolysis, cardiac failure with prolonged high-dose (>4 mg/kg/h >48 h) infusion.":
    "長時間の高用量投与（4 mg/kg/時超を48時間超）により、乳酸アシドーシス、横紋筋融解症、心不全が起こります。",
    "Renal (collecting duct AQP2)":
    "腎臓（集合管AQP2）",
    "Nephrogenic diabetes insipidus (impairs vasopressin signaling); chronic kidney disease with long-term use.":
    "腎性尿崩症（バソプレシンのシグナルを障害）が起こります。長期使用では慢性腎臓病もみられます。",
    "Seizure threshold":
    "けいれん閾値",
    "Dose-dependent seizure risk: 0.4% at ≤450 mg/day; markedly higher in eating-disorder patients, bulimia, or with concurrent stimulants":
    "用量依存的なけいれん発作のリスク：1日450 mg以下では0.4%です。摂食障害や過食症の患者、刺激薬の併用時には著しく高くなります。",
    "Thyroid (TSH)":
    "甲状腺（TSH）",
    "Hypothyroidism in 5-35% of chronic users; goiter possible.":
    "長期使用者の5〜35%に甲状腺機能低下症が起こります。甲状腺腫がみられることもあります。",
    "Chronic neurotoxicity risk.":
    "長期的な神経毒性のリスクがあります。",
    "auditory hair cells (mechanism unclear, possibly NMDA-related)":
    "聴覚の有毛細胞（機序は不明、NMDA関連の可能性）",
    "Bilateral sensorineural hearing loss reported in MT-45 users in Sweden 2014 cluster: distinctive of this compound, not shared with other opioids.":
    "2014年にスウェーデンで集中的に発生した事例で、MT-45使用者に両側性の感音難聴が報告されました。この化合物に特有のもので、他のオピオイドにはみられません。",
    "Marketed as 'bladder friendly' but unsubstantiated: 3 months of dosing in mice produced bladder inflammation and fibrosis plus tubular and glomerular renal damage, similar to comparable chronic-ketamine models.":
    "「膀胱にやさしい」と宣伝されましたが、根拠はありません。マウスに3か月間投与すると、膀胱の炎症と線維化に加え、尿細管と糸球体の障害が生じ、同等のケタミン長期投与モデルと同様の結果でした。",
    "Proposed primary mediator of ketamine cystitis in chronic users":
    "長期使用者のケタミン性膀胱炎を引き起こす主な要因と考えられています。",
    "cardiac Na+ channel":
    "心筋Na⁺チャネル",
    "Norpropoxyphene blocks cardiac Na+ channels more potently than lidocaine, quinidine, procainamide → QRS widening, arrhythmias.":
    "ノルプロポキシフェンは、リドカイン、キニジン、プロカインアミドよりも強力に心筋Na⁺チャネルを遮断し、QRS幅の延長と不整脈を引き起こします。",
    "cardiovascular":
    "心血管系",
    "Hypertension, tachycardia; banned in some markets":
    "高血圧、頻脈。一部の市場では禁止されています。",
    "chest wall":
    "胸壁",
    "Wooden chest syndrome class risk.":
    "この系統に共通する、胸壁硬直（wooden chest syndrome）のリスクがあります。",
    "Wooden chest syndrome.":
    "胸壁硬直（wooden chest syndrome）が起こります。",
    "Wooden chest syndrome: class-shared; rapid IV / smoked / IV illicit exposure.":
    "胸壁硬直（wooden chest syndrome）：この系統に共通し、急速な静脈内投与、喫煙、違法な静脈内使用で起こります。",
    "connexin-43, adenosine A2A":
    "コネキシン43、アデノシンA2A",
    "Neuropsychiatric AEs (psychosis, suicidality): FDA black-box 2013.":
    "精神神経系の有害事象（精神病、自殺傾向）：2013年にFDAの枠組み警告が付されました。",
    "convulsant":
    "けいれん誘発",
    "Reported pro-convulsant in animals.":
    "動物でけいれんを促す作用が報告されています。",
    "diaphragm / chest wall (rigid chest)":
    "横隔膜・胸壁（胸壁硬直）",
    "Wooden chest syndrome more frequent and severe than with fentanyl due to extreme potency and rapid onset.":
    "極めて高い効力と速い作用発現のため、胸壁硬直（wooden chest syndrome）はフェンタニルよりも頻度が高く、重度です。",
    "diaphragm / chest wall musculature (chest wall rigidity)":
    "横隔膜・胸壁の筋肉（胸壁硬直）",
    "Rapid IV bolus or high-dose smoked / IV illicit use causes 'wooden chest syndrome': laryngeal closure + thoracic skeletal muscle hypertonia via central MOR-dopaminergic pathway. Sudden ventilatory failure within seconds-minutes of dose; reversible with naloxone OR neuromuscular blockade.":
    "急速な静脈内ボーラス投与、高用量の喫煙、違法な静脈内使用は、「wooden chest syndrome」（胸壁硬直）を引き起こします。これは、中枢のMOR・ドパミン経路を介した喉頭の閉鎖と胸部骨格筋の過緊張です。投与から数秒〜数分以内に突然換気ができなくなります。ナロキソンまたは筋弛緩薬で回復します。",
    "Direct hERG and KCNQ1 block at low-μM concentrations in zebrafish hearts produces conduction delay and bradyarrhythmia: distinct from sympathomimetic tachycardia; documented MDPV cardiac deaths often show conduction abnormalities":
    "ゼブラフィッシュの心臓では、低μM濃度でhERGとKCNQ1を直接遮断し、伝導遅延と徐脈性不整脈を起こします。これは交感神経刺激による頻脈とは異なります。記録されているMDPVによる心臓死では、しばしば伝導異常がみられます。",
    "QT prolongation, TdP, sudden cardiac death. ECG before initiation and at steady state recommended; risk ↑ above 100 mg/d.":
    "QT延長、TdP、心臓突然死。開始前と定常状態で心電図検査が推奨されます。1日100 mgを超えるとリスクが高まります。",
    "QT prolongation, TdP. Drug withdrawn from US (2010), EU (2009), UK (2005) primarily for this reason.":
    "QT延長、TdP。主にこの理由で、米国（2010年）、EU（2009年）、英国（2005年）で市場から回収されました。",
    "QTc prolongation, torsade de pointes; FDA black-box restriction limits dose to 40 mg (20 mg in elderly/CYP2C19 PMs).":
    "QTc延長、トルサード・ド・ポワント。FDAの枠組み警告により、用量は40 mg（高齢者とCYP2C19の低代謝者では20 mg）に制限されています。",
    "hERG (DCT metabolite)":
    "hERG（DCT代謝物）",
    "DDCT/DCT metabolite shows greater hERG potency than parent; contributes to QTc effect.":
    "DDCT・DCT代謝物は、親化合物よりもhERGに対する効力が高く、QTcへの作用に寄与します。",
    "hERG (Kv11.1)":
    "hERG（Kv11.1）",
    "IC50 1.46 µM (HEK293, 36°C, +20 mV); APD90 prolongation in guinea pig ventricular myocytes IC50 0.73 µM. Clinical exposure at therapeutic doses (peak free conc ~1-2 nM) is well below this, but supratherapeutic / 'lean' culture doses (often 240-480 mL syrup = 240-480 mg promethazine) drive plasma concentrations into the µM range. Multiple reports of QT prolongation and torsades; FDA labeling carries QT warning. Despite hERG block, transmural dispersion of repolarization is preserved → clinical torsades risk lower than expected from in vitro data.":
    "IC50は1.46 µM（HEK293、36°C、+20 mV）で、モルモットの心室筋細胞におけるAPD90延長のIC50は0.73 µMです。治療用量での臨床曝露（遊離型の最高濃度約1〜2 nM）はこれを大きく下回りますが、治療域を超える量や「リーン」文化での量（多くはシロップ240〜480 mL＝プロメタジン240〜480 mg）では、血漿中濃度がµMの範囲に達します。QT延長とトルサードの報告が複数あり、FDAの添付文書にはQTに関する警告が記載されています。hERGを遮断しても、再分極の貫壁性のばらつきは保たれるため、臨床でのトルサードのリスクは、in vitroのデータから予想されるよりも低くなります。",
    "QTc prolongation, torsades-de-pointes, sudden cardiac death. The dominant lethal hazard. Documented at standard anti-addictive doses (8-10 mg/kg) in healthy individuals without pre-existing cardiac disease.":
    "QTc延長、トルサード・ド・ポワント、心臓突然死。最も主要な致死的リスクです。心疾患の既往がない健康な人でも、依存症治療の標準用量（8〜10 mg/kg）で記録されています。",
    "hERG / Na+ channel":
    "hERG・Na⁺チャネル",
    "Same cardiotoxicity profile as dextropropoxyphene: withdrawn from market.":
    "デキストロプロポキシフェンと同じ心毒性の特徴を持ち、市場から回収されました。",
    "hERG / Na+ channels":
    "hERG・Na⁺チャネル",
    "Overdose: QRS widening, QT prolongation, ventricular arrhythmia; TCA-like cardiotoxicity profile.":
    "過剰摂取：QRS幅の延長、QT延長、心室性不整脈が起こり、TCAに似た心毒性を示します。",
    "IC50 0.13 µM at hERG: would prohibit clinical development without medchem reduction of this liability":
    "hERGに対するIC50は0.13 µMで、構造の改良によってこの問題を軽減しない限り、臨床開発は困難です。",
    "hepatocytes (flavokavain B)":
    "肝細胞（フラボカバインB）",
    "Rare fulminant hepatitis; 60+ case reports: leaf/stem-derived preparations and ethanol extraction implicated.":
    "まれに劇症肝炎が起こります。症例報告は60件以上あり、葉や茎を原料とする製品やエタノール抽出の関与が示唆されています。",
    "hepatocytes (idiosyncratic)":
    "肝細胞（特異体質性）",
    "Idiosyncratic fatal hepatic failure (21+ documented cases, 13 deaths/transplants), withdrawn from US market 2005 (FDA black box 1999)":
    "特異体質性の致死的な肝不全（記録された症例21件以上、うち死亡・移植13件）が起こり、2005年に米国市場から回収されました（1999年にFDAの枠組み警告）。",
    "myeloid progenitors (mechanism unclear)":
    "骨髄系前駆細胞（機序は不明）",
    "Agranulocytosis caused FDA withdrawal":
    "無顆粒球症のため、FDAの承認が取り消されました。",
    "myocardial Na+/Ca2+: catecholamine sensitization":
    "心筋のNa⁺/Ca²⁺：カテコールアミンへの感受性増大",
    "Sudden cardiac death from VF with even minor adrenergic stress.":
    "わずかなアドレナリン性のストレスでも、心室細動による心臓突然死が起こります。",
    "pulmonary vasculature (aminorex-class)":
    "肺血管（アミノレクス系）",
    "Parent aminorex causes pulmonary arterial hypertension (1960s clinical disaster).":
    "親化合物のアミノレクスは、肺動脈性肺高血圧症を引き起こします（1960年代の薬害）。",
    "respiratory depression":
    "呼吸抑制",
    "MOR agonism means overdoses produce opioid-type respiratory depression: UNLIKE pure NMDA antagonists like ketamine. Naloxone-reversible respiratory depression has been reported in fatalities.":
    "MOR作動作用があるため、過剰摂取ではオピオイド型の呼吸抑制が起こります。この点は、ケタミンのような純粋なNMDA受容体拮抗薬とは異なります。死亡例では、ナロキソンで回復する型の呼吸抑制が報告されています。",
    "Microgram-active → extreme overdose risk; naloxone reversible but may require multiple doses.":
    "マイクログラム単位で作用するため、過剰摂取のリスクが極めて高くなります。ナロキソンで回復しますが、複数回の投与が必要になることがあります。",
    "ryanodine receptor (RYR1): MH trigger":
    "リアノジン受容体（RYR1）：悪性高熱症の誘因",
    "Malignant hyperthermia in susceptible individuals.":
    "素因のある人では、悪性高熱症が起こります。",
    "seizure threshold (normeperidine)":
    "けいれん閾値（ノルメペリジン）",
    "Repeated dosing → normeperidine accumulation → tremor, myoclonus, generalized seizures: naloxone does NOT reverse.":
    "繰り返し投与するとノルメペリジンが蓄積し、震え、ミオクローヌス、全般発作につながります。ナロキソンでは回復しません。",
    "skin (immune-mediated)":
    "皮膚（免疫介在性）",
    "Stevens-Johnson syndrome / toxic epidermal necrolysis in ~1/1000 (epilepsy) to ~1/2500 (bipolar). Slow titration (25 mg×2 wk, 50 mg×2 wk, then up to 100-200 mg) reduces risk roughly 10-fold. Risk amplified by valproate co-administration.":
    "スティーブンス・ジョンソン症候群／中毒性表皮壊死融解症が、約1000人に1人（てんかん）から約2500人に1人（双極性障害）に起こります。ゆっくり増量すると（25 mgを2週間、50 mgを2週間、その後100〜200 mgまで）、リスクは約10分の1に下がります。バルプロ酸の併用でリスクが高まります。",
    "tissue toxicity (illicit krokodil preparation)":
    "組織毒性（違法に作られたクロコダイル）",
    "Devastating necrotising soft-tissue lesions in krokodil users are caused by reactive impurities (phosphorus, iodine, hydrochloric acid) from clandestine codeine→desomorphine synthesis: NOT desomorphine itself.":
    "クロコダイル使用者にみられる重度の壊死性軟部組織病変は、コデインからデソモルヒネを密造する際に生じる反応性の不純物（リン、ヨウ素、塩酸）によるもので、デソモルヒネ自体によるものではありません。",
    "vasculature":
    "血管系",
    "Severe hypertension, cerebral hemorrhage, MI: ≥5 deaths attributed; banned by FDA from supplements 2013":
    "重度の高血圧、脳出血、心筋梗塞が起こり、5人以上の死亡との関連が指摘されています。2013年にFDAがサプリメントへの使用を禁止しました。",
    "α1 adrenergic":
    "α1アドレナリン受容体",
    "Severe peripheral vasoconstriction: limb necrosis and amputation cases (Sweden 2007)":
    "重度の末梢血管収縮：四肢の壊死と切断の症例があります（2007年、スウェーデン）。",
    # Myths, their citations, and water & heat
    "Green tea extract is an effective weight-loss supplement.":
    "緑茶抽出物は、減量に有効なサプリメントである",
    "In trials it does **not produce clinically meaningful weight loss**. A Cochrane review found a pooled difference of 0.04 kg across six trials outside Japan, judged not clinically important; eight trials in Japan, too different to pool, favored green tea by 0.2 to 3.5 kg. An earlier meta-analysis estimated a 1.3 kg loss, which its authors called a small effect, and over 12 weeks an extract changed neither resting energy expenditure nor body composition.":
    "臨床試験では、**臨床的に意味のある体重減少はみられていません**。コクランレビューでは、日本国外の6件の試験を統合した差は0.04 kgで、臨床的に重要ではないと判断されました。日本国内の8件は、ばらつきが大きいため統合できず、緑茶群のほうが0.2〜3.5 kg多く減少していました。それ以前のメタ解析では1.3 kgの減少と推定されましたが、著者らはこれを小さな効果としています。また、12週間の試験では、抽出物は安静時のエネルギー消費量も体組成も変化させませんでした。",
    "Cochrane review, 2012":
    "コクランレビュー、2012年",
    "meta-analysis, −1.31 kg":
    "メタ解析、−1.31 kg",
    "12-week randomized trial":
    "12週間のランダム化試験",
    "You must wait 3 months between uses":
    "使用の間隔は3か月空けなければならない",
    "An uncited community rule of thumb. No reliable data supports a fixed recovery clock. What **is** measured is same-session tolerance: a second dose the same night gives diminished returns and a worse comedown, not a better peak.":
    "出典のない、コミュニティの経験則です。決まった回復期間を裏づける信頼できるデータはありません。実際に**測定されている**のは、同じセッション内での耐性です。同じ夜に2回目を摂取しても、ピークが良くなることはなく、得られる効果は減り、作用が切れたあとの不調がひどくなります。",
    "Farré 2015 · repeated doses 4 h apart":
    "Farré 2015 · 4時間間隔での反復投与",
    "Peiró 2013 · single vs. repeated dose PK/PD":
    "Peiró 2013 · 単回投与と反復投与のPK/PDの比較",
    "MDMA plus an SSRI is dangerous":
    "MDMAとSSRIの併用は危険である",
    "Mostly a myth. Serotonin reuptake inhibitors occupy SERT and **blunt** MDMA's effects: you feel *less*, not more. Serotonin syndrome from MDMA is real, but it overwhelmingly involves **MAOIs** or several serotonergic drugs together, not an SSRI on its own.":
    "ほとんどは誤解です。セロトニン再取り込み阻害薬はSERTを占有し、MDMAの作用を**弱めます**。感じる作用は強くなるのではなく、弱くなります。MDMAによるセロトニン症候群は実在しますが、その圧倒的多数は、SSRI単独ではなく、**MAOI**や複数のセロトニン作用薬との併用によるものです。",
    "Liechti 2000 · citalopram attenuates MDMA":
    "Liechti 2000 · シタロプラムがMDMAの作用を減弱",
    "Hysek 2012 · duloxetine blocks MDMA effects":
    "Hysek 2012 · デュロキセチンがMDMAの作用を遮断",
    "It burns holes in your brain":
    "脳に穴が開く",
    "No. Human imaging shows a reduced serotonin-transporter (SERT) binding **association**: a surrogate marker, not holes or lesions, and probably a reversible downregulation; long-abstinent users show no lasting deficit. The frightening picture came from primate studies dosing far higher and more often than people ever do, and the notorious 2002 paper claiming dopamine-neuron death was **retracted** after the animals turned out to have been given **methamphetamine, not MDMA**.":
    "いいえ。ヒトの画像研究が示しているのは、セロトニントランスポーター（SERT）への結合の低下との**関連**です。これは代替指標であって、穴や病変ではなく、おそらく可逆的な発現低下です。長期間使用をやめている人には、持続的な低下はみられません。恐ろしいイメージのもとになったのは、人が実際に使うよりもはるかに高用量かつ高頻度で投与した霊長類の研究です。ドパミン神経の死を主張した悪名高い2002年の論文は、動物に投与されていたのが**MDMAではなくメタンフェタミン**だったと判明し、**撤回**されました。",
    "Roberts 2016 · SERT-imaging meta-analysis":
    "Roberts 2016 · SERT画像研究のメタ解析",
    "Selvaraj 2009 · no deficit in former users":
    "Selvaraj 2009 · 過去の使用者に低下なし",
    "the 2002 Science paper, retracted in 2003":
    "2002年の『Science』誌の論文、2003年に撤回",
    "It's an outrageous scandal… another example of a certain breed of scientist who appear to do research on illegal drugs mainly to show what the governments want them to show.":
    "とんでもないスキャンダルだ……政府が示してほしいことを示すためだけに違法薬物の研究をしているように見える、ある種の科学者たちの新たな一例だ。",
    "Leslie Iversen, pharmacologist, to The Scientist on the retraction":
    "薬理学者レスリー・アイバーセン、撤回について『The Scientist』誌に語った言葉",
    "Taking vitamin B12 makes nitrous oxide safe":
    "ビタミンB12を摂れば、亜酸化窒素は安全になる",
    "It does not. Nitrous oxide does not use up a store of B12 — it **oxidizes the cobalt ion** of whatever cobalamin is present, including a supplement, so the vitamin is still there and no longer works as the cofactor of methionine synthase. Spinal cord degeneration has been reported in heavy users who were taking B12 on their own, with normal serum B12 and raised methylmalonic acid and homocysteine. **No controlled study has tested whether supplementing prevents this** — B12 is the usual treatment after stopping, not cover for continuing.":
    "なりません。亜酸化窒素は、蓄えられたB12を使い果たすのではなく、サプリメントを含め、そこにあるコバラミンの**コバルトイオンを酸化します**。そのため、ビタミンは残っていても、メチオニン合成酵素の補因子としては働かなくなります。自分でB12を摂取していた多量使用者でも、血清B12が正常で、メチルマロン酸とホモシステインが上昇した状態で脊髄の変性が報告されています。**補充によって予防できるかを検証した対照試験はありません**。B12は使用をやめたあとの通常の治療であり、使い続けるための備えにはなりません。",
    "Temple 2022 · four cases of subacute combined degeneration despite self-administered B12":
    "Temple 2022 · B12を自己投与していたにもかかわらず起きた亜急性連合性脊髄変性症4例",
    "Graves 2025 · toxicity with an elevated serum B12 from prophylactic self-supplementation":
    "Graves 2025 · 予防目的の自己補充で血清B12が高値だったにもかかわらず起きた中毒",
    "Oussalah 2019 · calls for evaluation of whether correcting B12 would prevent toxicity":
    "Oussalah 2019 · B12の補正が毒性を防ぐかどうかの評価を求める",
    "Flippo 1993 · the oxidation that inactivates cobalamin":
    "Flippo 1993 · コバラミンを失活させる酸化反応",
    "Marsden 2022 · B12 replacement the treatment of choice, after stopping":
    "Marsden 2022 · 使用中止後のB12補充が第一選択の治療",
    "A normal B12 blood test means nitrous oxide has done no damage":
    "血液検査でB12が正常なら、亜酸化窒素による障害はない",
    "A normal result is expected and does not rule it out. The deficiency is **functional**: serum B12 was normal or raised in 133 of 243 case-series subjects, and across 574 users total B12 was low in only 42.2% (n=486) while homocysteine was raised in 79.7% (n=429) and methylmalonic acid in 79.6% of the 98 tested. European laboratory medicine's committee calls B12 levels **falsely reassuring** and puts homocysteine and methylmalonic acid at the center of the diagnosis.":
    "正常値が出ることは珍しくなく、障害がないとは言い切れません。これは**機能的な**欠乏です。症例集積では、対象者243人中133人で血清B12が正常または高値でした。また、使用者574人のうち、総B12が低かったのは42.2%（n=486）にとどまる一方、ホモシステインは79.7%（n=429）で、メチルマロン酸は検査を受けた98人の79.6%で上昇していました。欧州の臨床検査医学の委員会は、B12値は**誤った安心感を与える**とし、ホモシステインとメチルマロン酸を診断の中心に据えています。",
    "Marsden 2022 · serum B12 normal or raised in 133/243 case-series subjects":
    "Marsden 2022 · 症例集積の243人中133人で血清B12が正常または高値",
    "Ménétrier 2023 · 23 case series, 574 users: tHcy 79.7%, MMA 79.6% abnormal":
    "Ménétrier 2023 · 症例集積23件、使用者574人：tHcyは79.7%、MMAは79.6%で異常",
    "Grzych 2025 (EFLM position paper) · B12 may be falsely reassuring; HCY and MMA central":
    "Grzych 2025（EFLMの見解書）· B12は誤った安心感を与えることがあり、HCYとMMAが診断の中心",
    "More vitamin D is better, and megadoses are safe":
    "ビタミンDは多いほど良く、大量に摂っても安全である",
    "Not supported. In a trial of 2,256 women aged 70 and over, a single **500,000 IU** dose each year for 3 to 5 years **increased** falls (incidence rate ratio 1.15, 95% CI 1.02–1.30) and fractures (rate ratio 1.26, 95% CI 1.00–1.59). In 311 healthy adults aged 55 to 70, 3 years of 4,000 or 10,000 IU a day gave statistically significant **lower** radial bone density than 400 IU a day, and tibial density was lower with 10,000 IU a day; bone strength did not differ significantly. The National Academies set the adult upper limit at **4,000 IU a day**, from a no-adverse-effect intake of 10,000 IU a day.":
    "根拠はありません。70歳以上の女性2,256人を対象とした試験では、年1回**500,000 IU**を3〜5年間投与したところ、転倒（発生率比1.15、95%信頼区間1.02〜1.30）と骨折（率比1.26、95%信頼区間1.00〜1.59）が**増加しました**。55〜70歳の健康な成人311人では、1日4,000 IUまたは10,000 IUを3年間摂取した群で、1日400 IUの群よりも橈骨の骨密度が統計学的に有意に**低く**なりました。脛骨の骨密度も1日10,000 IUの群で低くなりましたが、骨強度に有意な差はありませんでした。全米アカデミーズは、有害な影響がみられなかった1日10,000 IUという摂取量をもとに、成人の上限を**1日4,000 IU**と定めています。",
    "Sanders 2010 · annual 500,000 IU, falls and fractures":
    "Sanders 2010 · 年1回500,000 IU、転倒と骨折",
    "Burt 2019 · 4,000 and 10,000 IU/day for 3 years vs 400 IU/day":
    "Burt 2019 · 1日4,000 IUおよび10,000 IUを3年間、1日400 IUと比較",
    "IOM 2011 · upper limit of 4,000 IU/day and its NOAEL basis":
    "IOM 2011 · 上限1日4,000 IUと、その根拠となるNOAEL",
    "Vitamin D lifts mood or prevents depression":
    "ビタミンDは気分を高める、またはうつ病を予防する",
    "Not shown. In VITAL-DEP, 18,353 adults aged 50 and over took 2,000 IU of vitamin D3 a day or placebo for a median of 5.3 years: vitamin D3 made **no statistically significant difference** in the incidence or recurrence of depression, in clinically relevant depressive symptoms, or in the change in mood scores. The NIH Office of Dietary Supplements likewise notes that supplementation has not been shown to prevent depression or treat depressive symptoms in clinical trials.":
    "示されていません。VITAL-DEP試験では、50歳以上の成人18,353人が、1日2,000 IUのビタミンD3またはプラセボを中央値5.3年間摂取しました。ビタミンD3は、うつ病の発症や再発、臨床的に意味のある抑うつ症状、気分スコアの変化のいずれにも、**統計学的に有意な差をもたらしませんでした**。米国国立衛生研究所（NIH）のダイエタリーサプリメント局も、臨床試験において、補充がうつ病を予防したり抑うつ症状を治療したりすることは示されていないとしています。",
    "Okereke 2020 · VITAL-DEP, 2,000 IU/day for a median of 5.3 years":
    "Okereke 2020 · VITAL-DEP、1日2,000 IUを中央値5.3年間",
    "NIH ODS fact sheet · no depression benefit shown in trials":
    "NIH ODSファクトシート · 臨床試験でうつ病への効果は示されず",
    "Sip to thirst":
    "のどの渇きに合わせて少しずつ",
    "Stimulants blunt thirst without changing how much fluid you need: not much more than usual unless you're dancing or in the heat. Sip to thirst; don't force water. A dry mouth is low saliva, not dehydration.":
    "刺激薬は、必要な水分量を変えずに、のどの渇きを感じにくくします。踊っているときや暑い場所にいるときを除けば、必要な量は普段とあまり変わりません。のどの渇きに合わせて少しずつ飲み、無理に水を飲まないでください。口の渇きは唾液が減っているためで、脱水ではありません。",
    "≈ 1 glass / hour":
    "1時間にコップ約1杯",
    "MDMA heats you up on its own, so sip water while active: about a glass (250 mL) an hour, less at rest. **More is not safer:** too much plain water drops your sodium dangerously low. Favor electrolytes over gulping water.":
    "MDMAはそれ自体が体温を上げるため、体を動かしている間は水を少しずつ飲んでください。目安は1時間にコップ約1杯（250 mL）で、安静時はそれより少なめにします。**多いほど安全というわけではありません**。水だけを飲みすぎると、体内のナトリウムが危険なほど低下します。水をがぶ飲みするより、電解質を含む飲み物を選んでください。",
    "Stimulants blunt thirst without changing how much fluid you need: not much more than usual unless you're moving hard or in the heat. Sip to thirst; don't force water. On a long session, remember to eat.":
    "刺激薬は、必要な水分量を変えずに、のどの渇きを感じにくくします。激しく動いているときや暑い場所にいるときを除けば、必要な量は普段とあまり変わりません。のどの渇きに合わせて少しずつ飲み、無理に水を飲まないでください。長時間に及ぶときは、食事も忘れないでください。",
}
# fmt: on
