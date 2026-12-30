"""Reviewed Japanese translations for substance mechanism prose.

Keys are exact English mechanismOfAction summary/description strings. These are
kept separate from general UI translations because their source prose comes from
the curated pharmacology database. Mechanistic uncertainty and model limitations
must remain visible in Japanese.

Terminology references:
- Japanese Pharmaceutical Society, drug receptors / agonists:
  https://www.pharm.or.jp/words/word00963.html
- Japanese Neuropsychopharmacology Society, SSRI terminology:
  https://www.jsnp-org.jp/news/img/guidelines_20251101.pdf
- Japanese Society of Psychiatry and Neurology, pharmacological terminology:
  https://www.jspn.or.jp/modules/advocacy/index.php?content_id=83
- PMDA package inserts use 薬物動態, 消失半減期, 活性代謝物, 禁忌, and 相互作用;
  receptor-occupancy usage is also present in PMDA clinical-pharmacology reviews:
  https://www.pmda.go.jp/drugs/2019/P20190704001/400093000_30100AMX00007000_K101_1.pdf
- PMDA prescribing information example with 活性代謝物 and 薬物動態:
  https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/830001_6250019F1152_1_10
"""

# English source prose -> Japanese. Keep identifiers, units, receptor labels,
# confidence qualifiers, and route-specific caveats faithful to the source.
# An empty string is awaiting its translation and shows in English (see ja_fill.py).
# The formatter is off: each new translation keeps its own line below the English.
# fmt: off
JA_MOA = {
    "Non-Selective Adenosine Receptor Antagonist": "非選択的アデノシン受容体拮抗薬",
    "Competitively antagonizes adenosine A1 and A2A receptors. Adenosine normally promotes sleep and suppresses arousal; blocking its receptors increases wakefulness and alertness. A2A antagonism in the striatum indirectly enhances dopaminergic signaling. At supratherapeutic doses it also inhibits phosphodiesterases (raising intracellular cAMP), but this effect is minor at normal dietary doses.": "アデノシンA1およびA2A受容体を競合的に拮抗します。通常、アデノシンは睡眠を促し覚醒を抑えるため、その受容体を遮断すると覚醒と注意力が高まります。線条体でのA2A受容体拮抗は、ドパミン作動性シグナルを間接的に増強します。治療用量を超える用量ではホスホジエステラーゼも阻害して細胞内cAMPを増加させますが、通常の食事摂取量ではこの作用は小さいです。",
    "NMDA Receptor Antagonist (Open-Channel Blocker)": "NMDA受容体拮抗薬（開口チャネル遮断薬）",
    "Binds inside the NMDA receptor's open pore, so it blocks channels that are already active, preferentially those on tonically firing inhibitory interneurons. Removing that inhibition disinhibits cortical pyramidal cells and produces a glutamate surge, which is a different account of the effect than simple receptor blockade. Downstream AMPA activation and mTOR signaling are the leading explanation for the antidepressant response, which outlasts the drug itself by days. The S-enantiomer is several times more potent at NMDA than the R.": "NMDA受容体の開口孔内に結合し、すでに活性化しているチャネルを遮断します。特に、持続的に発火する抑制性介在ニューロン上のチャネルに作用します。その抑制が取り除かれると皮質の錐体細胞に対する脱抑制が起こり、グルタミン酸が急増します。これは単純な受容体遮断とは異なる作用機序の説明です。その下流にあるAMPA受容体の活性化とmTORシグナル伝達が、薬自体の作用が切れた後も数日続く抗うつ反応の有力な説明とされます。S体はNMDA受容体に対してR体より数倍強い効力を示します。",
    "AMP-Activated Protein Kinase (AMPK) Activator": "AMP活性化プロテインキナーゼ（AMPK）活性化薬",
    "Exact mechanism not fully established. Inhibits mitochondrial respiratory complex I, raising the cellular AMP:ATP ratio, which activates AMP-activated protein kinase (AMPK). AMPK activation suppresses hepatic gluconeogenesis and improves peripheral insulin sensitivity. Does not stimulate insulin secretion and does not cause hypoglycemia when used alone. May also modulate the gut microbiome and raise GLP-1 levels.": "正確な作用機序は完全には確立されていません。ミトコンドリア呼吸鎖複合体Iを阻害して細胞内AMP／ATP比を上昇させ、AMP活性化プロテインキナーゼ（AMPK）を活性化します。AMPKの活性化は肝糖新生を抑制し、末梢のインスリン感受性を改善します。インスリン分泌を刺激せず、単独使用では低血糖を起こしません。腸内細菌叢を調節し、GLP-1濃度を上昇させる可能性もあります。",
    "Activates GLP-1 receptors, increasing glucose-dependent insulin secretion and slowing gastric emptying.": "GLP-1受容体を活性化し、血糖依存性のインスリン分泌を促進するとともに、胃排出を遅らせます。",
    "Closes ATP-sensitive potassium channels on pancreatic beta cells, increasing insulin release.": "膵β細胞のATP感受性カリウムチャネルを閉鎖し、インスリン分泌を増加させます。",
    "Inhibits the sodium-glucose cotransporter 2 in the kidneys, increasing urinary glucose excretion.": "腎臓のナトリウム・グルコース共輸送体2（SGLT2）を阻害し、尿中へのグルコース排泄を増加させます。",
    "Sodium-glucose co-transporter 2 (SGLT2) is the predominant transporter responsible for reabsorption of glucose from the glomerular filtrate back into the circulation. Empagliflozin is an inhibitor of SGLT2. By inhibiting SGLT2, empagliflozin reduces renal reabsorption of filtered glucose and lowers the renal threshold for glucose, and thereby increases urinary glucose excretion.": "ナトリウム・グルコース共輸送体2（SGLT2）は、糸球体濾液から循環血中へのグルコース再吸収を担う主要な輸送体です。エンパグリフロジンはSGLT2阻害薬であり、濾過されたグルコースの腎再吸収を減らして腎性グルコース閾値を下げ、尿中グルコース排泄を増加させます。",
    "HMG-CoA Reductase Inhibitor (Statin)": "HMG-CoA還元酵素阻害薬（スタチン）",
    "Competitively inhibits 3-hydroxy-3-methylglutaryl-coenzyme A (HMG-CoA) reductase, the rate-limiting enzyme in hepatic cholesterol synthesis. Reduced intracellular cholesterol upregulates LDL receptor expression on hepatocytes, increasing LDL clearance from the blood. Also produces pleiotropic effects including improved endothelial function and anti-inflammatory activity.": "肝臓でのコレステロール合成の律速酵素である3-ヒドロキシ-3-メチルグルタリルCoA（HMG-CoA）還元酵素を競合的に阻害します。細胞内コレステロールの減少により肝細胞のLDL受容体発現が増え、血中からのLDL除去が促進されます。内皮機能の改善や抗炎症作用など、多面的な作用も示します。",
    "Angiotensin-Converting Enzyme (ACE) Inhibitor": "アンジオテンシン変換酵素（ACE）阻害薬",
    "Inhibits angiotensin-converting enzyme (ACE), preventing the conversion of angiotensin I to angiotensin II, a potent vasoconstrictor. Also reduces degradation of bradykinin, a vasodilator. The net effect is decreased peripheral vascular resistance, reduced aldosterone secretion, and lower blood pressure. ACE inhibitors also reduce cardiac remodeling after myocardial infarction.": "アンジオテンシン変換酵素（ACE）を阻害し、強力な血管収縮物質であるアンジオテンシンIからアンジオテンシンIIへの変換を妨げます。また、血管拡張物質ブラジキニンの分解も抑制します。その結果、末梢血管抵抗とアルドステロン分泌が低下し、血圧が下がります。ACE阻害薬は心筋梗塞後の心リモデリングも抑制します。",
    "Blocks angiotensin II from binding to its receptor, stopping the vasoconstriction it causes.": "アンジオテンシンIIの受容体への結合を遮断し、それによる血管収縮を抑えます。",
    "Angiotensin II is a potent vasoconstrictor, the primary vasoactive hormone of the renin-angiotensin system, and an important component in the pathophysiology of hypertension. It also stimulates aldosterone secretion by the adrenal cortex. Losartan and its principal active metabolite block the vasoconstrictor and aldosterone-secreting effects of angiotensin II by selectively blocking the binding of angiotensin II to the AT 1 receptor found in many tissues, (e.g., vascular smooth muscle, adrenal gland). There is also an AT 2 receptor found in many tissues but it is not known to be associated with cardiovascular homeostasis. Neither losartan nor its principal active metabolite exhibits any partial agonist activity at the AT 1 receptor, and both have much greater affinity (about 1000-fold) for the AT 1 receptor than for the AT 2 receptor. In vitro binding studies indicate that losartan is a reversible, competitive inhibitor of the AT 1 receptor.": "アンジオテンシンIIは強力な血管収縮物質であり、レニン・アンジオテンシン系の主要な血管作動性ホルモンとして、高血圧の病態に重要な役割を果たします。また、副腎皮質からのアルドステロン分泌を刺激します。ロサルタンおよびその主活性代謝物は、多くの組織（血管平滑筋、副腎など）に存在するAT1受容体へのアンジオテンシンIIの結合を選択的に遮断し、血管収縮作用とアルドステロン分泌作用を阻害します。AT2受容体も多くの組織に存在しますが、心血管系の恒常性との関連は明らかではありません。ロサルタンと主活性代謝物はいずれもAT1受容体で部分作動薬としての作用を示さず、AT2受容体よりAT1受容体に対して約1,000倍高い親和性を持ちます。In vitro結合試験では、ロサルタンはAT1受容体の可逆的競合阻害薬であることが示されています。",
    "Calcium Channel Blocker (Dihydropyridine)": "カルシウムチャネル遮断薬（ジヒドロピリジン系）",
    "Blocks L-type voltage-gated calcium channels in vascular smooth muscle, reducing calcium influx and causing vasodilation. Primarily acts on arterial smooth muscle with minimal cardiac effects at therapeutic doses. Reduces peripheral vascular resistance and blood pressure.": "血管平滑筋のL型電位依存性カルシウムチャネルを遮断し、カルシウム流入を減らして血管を拡張させます。主に動脈平滑筋に作用し、治療用量では心臓への作用は小さいです。末梢血管抵抗と血圧を低下させます。",
    "Blocks beta-1 adrenergic receptors in the heart, reducing heart rate and contraction force.": "心臓のβ1アドレナリン受容体を遮断し、心拍数と収縮力を低下させます。",
    "Lopressor is a beta 1 -selective (cardioselective) adrenergic receptor blocker. This preferential effect is not absolute, however, and at higher plasma concentrations, Lopressor also inhibits beta 2 -adrenoreceptors, chiefly located in the bronchial and vascular musculature. Clinical pharmacology studies have demonstrated the beta-blocking activity of metoprolol, as shown by (1) reduction in heart rate and cardiac output at rest and upon exercise, (2) reduction of systolic blood pressure upon exercise, (3) inhibition of isoproterenol-induced tachycardia, and (4) reduction of reflex orthostatic tachycardia.": "Lopressorはβ1選択性（心臓選択性）のアドレナリン受容体遮断薬です。ただし、この選択性は絶対的ではなく、血漿中濃度が高くなると、主に気管支および血管の筋組織に存在するβ2アドレナリン受容体も阻害します。臨床薬理試験では、安静時および運動時の心拍数と心拍出量の低下、運動時の収縮期血圧の低下、イソプロテレノール誘発性頻脈の抑制、起立時反射性頻脈の抑制により、メトプロロールのβ遮断作用が示されています。",
    "β-Adrenergic Receptor Antagonist": "βアドレナリン受容体拮抗薬",
    "Competitively blocks β-adrenergic receptors, preventing the effects of catecholamines. β1-selective agents primarily reduce heart rate and cardiac contractility. Non-selective agents also block β2 receptors in bronchial smooth muscle and peripheral vasculature. Used for hypertension, arrhythmias, heart failure, and performance anxiety.": "βアドレナリン受容体を競合的に遮断し、カテコールアミンの作用を妨げます。β1選択的薬は主に心拍数と心収縮力を低下させます。非選択的薬は気管支平滑筋および末梢血管のβ2受容体も遮断します。高血圧、不整脈、心不全、パフォーマンス不安に用いられます。",
    "Irreversible Cyclooxygenase (COX) Inhibitor": "不可逆的シクロオキシゲナーゼ（COX）阻害薬",
    "Irreversibly inhibits cyclooxygenase enzymes by acetylating a serine residue in the active site. COX-1 inhibition in platelets prevents thromboxane A2 synthesis, irreversibly blocking platelet aggregation for the platelet's lifetime (7-10 days). COX-2 inhibition reduces prostaglandin synthesis, providing anti-inflammatory, analgesic, and antipyretic effects. The irreversible (covalent acetylation) mechanism is pharmacologically distinctive among NSAIDs.": "活性部位のセリン残基をアセチル化してシクロオキシゲナーゼを不可逆的に阻害します。血小板のCOX-1阻害はトロンボキサンA2合成を妨げ、血小板の寿命（7～10日）にわたり血小板凝集を不可逆的に阻害します。COX-2阻害はプロスタグランジン合成を減らし、抗炎症、鎮痛、解熱作用をもたらします。この不可逆的（共有結合性アセチル化）機序はNSAIDの中でも薬理学的に特徴的です。",
    "Vitamin K Epoxide Reductase Inhibitor (Anticoagulant)": "ビタミンKエポキシド還元酵素阻害薬（抗凝固薬）",
    "Inhibits vitamin K epoxide reductase (VKORC1), preventing recycling of vitamin K to its active reduced form. Reduced vitamin K is required for post-translational gamma-carboxylation of clotting factors II, VII, IX, and X, as well as anticoagulant proteins C and S. The anticoagulant effect is delayed (3-5 days) until pre-existing carboxylated clotting factors are cleared.": "ビタミンKエポキシド還元酵素（VKORC1）を阻害し、ビタミンKが活性型の還元型へ再生されるのを妨げます。還元型ビタミンKは、凝固因子II、VII、IX、Xおよび抗凝固タンパク質C、Sの翻訳後γ-カルボキシル化に必要です。既存のカルボキシル化凝固因子が消失するまで抗凝固作用の発現は遅れ（3～5日）、その後に効果が現れます。",
    "Directly inhibits factor Xa, blocking a step in the blood clotting cascade.": "第Xa因子を直接阻害し、血液凝固カスケードの一段階を遮断します。",
    "Binds the benzodiazepine site of GABA-A receptors containing the alpha-1 subunit, enhancing GABA's inhibitory action.": "α1サブユニットを含むGABA-A受容体のベンゾジアゼピン結合部位に結合し、GABAの抑制作用を増強します。",
    "Melatonin MT1/MT2 Receptor Agonist": "メラトニンMT1／MT2受容体作動薬",
    "Activates melatonin MT1 and MT2 receptors in the suprachiasmatic nucleus (SCN), the master circadian clock. MT1 activation suppresses SCN neuronal firing, promoting sleep onset; MT2 activation shifts circadian phase, entraining the sleep-wake cycle. Endogenous melatonin is secreted by the pineal gland in response to darkness, and exogenous melatonin mimics this signal.": "概日リズムの中枢である視交叉上核（SCN）のメラトニンMT1およびMT2受容体を活性化します。MT1活性化はSCNニューロンの発火を抑えて入眠を促し、MT2活性化は概日位相を変化させて睡眠・覚醒周期を同調させます。内因性メラトニンは暗期に松果体から分泌され、外因性メラトニンはこのシグナルを模倣します。",
    "Serotonin Antagonist and Reuptake Inhibitor (SARI)": "セロトニン拮抗・再取り込み阻害薬（SARI）",
    "Combines serotonin 5-HT2A receptor antagonism with serotonin reuptake inhibition (SERT blockade). The 5-HT2A antagonism predominates at lower doses, producing anxiolytic and sleep-promoting effects, while at higher antidepressant doses SERT inhibition enhances serotonergic neurotransmission. Also blocks α1-adrenergic and histamine H1 receptors, contributing to sedation.": "セロトニン5-HT2A受容体拮抗作用とセロトニン再取り込み阻害（SERT遮断）を併せ持ちます。低用量では5-HT2A受容体拮抗作用が優位となり、抗不安作用や睡眠促進作用を示します。より高い抗うつ用量ではSERT阻害がセロトニン神経伝達を増強します。α1アドレナリン受容体およびヒスタミンH1受容体も遮断し、鎮静に寄与します。",
    "Serotonin-Dopamine Antagonist (Second-Generation Antipsychotic)": "セロトニン・ドパミン拮抗薬（第二世代抗精神病薬）",
    "Antagonizes both dopamine D2 and serotonin 5-HT2A receptors. The 5-HT2A antagonism modulates dopamine release in the nigrostriatal pathway, reducing extrapyramidal side effects compared to first-generation agents. May improve negative symptoms and cognitive function. Individual agents differ in their affinity for additional receptors including H1, α1, and muscarinic receptors.": "ドパミンD2受容体とセロトニン5-HT2A受容体の両方を拮抗します。5-HT2A受容体拮抗作用は黒質線条体系のドパミン放出を調節し、第一世代薬と比べて錐体外路症状を減らします。陰性症状や認知機能を改善する可能性があります。H1、α1、ムスカリン受容体などへの親和性は薬ごとに異なります。",
    "Noradrenergic and Specific Serotonergic Antidepressant (NaSSA)": "ノルアドレナリン作動性・特異的セロトニン作動性抗うつ薬（NaSSA）",
    "Blocks presynaptic α2-adrenergic autoreceptors and heteroreceptors, increasing norepinephrine and serotonin release. Simultaneously blocks 5-HT2A, 5-HT2C, and 5-HT3 receptors, directing serotonergic activity through 5-HT1A receptors. Potent histamine H1 antagonism produces marked sedation and appetite stimulation, particularly at lower doses where antihistaminic effects predominate.": "シナプス前α2アドレナリン自己受容体およびヘテロ受容体を遮断し、ノルアドレナリンとセロトニンの放出を増加させます。同時に5-HT2A、5-HT2C、5-HT3受容体を遮断し、セロトニン作動性活性を5-HT1A受容体経路へ導きます。強いヒスタミンH1受容体拮抗作用により、顕著な鎮静と食欲増進をもたらします。特に低用量では抗ヒスタミン作用が優位となります。",
    "Wakefulness-Promoting Agent (Atypical Stimulant)": "覚醒促進薬（非定型精神刺激薬）",
    "Mechanism not fully established. Weakly inhibits the dopamine transporter (DAT), increasing extracellular dopamine; this is the only well-validated direct molecular target. Downstream of this it activates hypothalamic orexin/hypocretin neurons and raises histamine release in the tuberomammillary nucleus, both promoting wakefulness, and indirectly modulates norepinephrine, serotonin, and glutamate/GABA balance. Unlike amphetamines, it does not significantly release catecholamines.": "作用機序は完全には確立されていません。ドパミントランスポーター（DAT）を弱く阻害して細胞外ドパミンを増加させることが、十分に検証された唯一の直接的な分子標的です。その下流で視床下部のオレキシン／ヒポクレチンニューロンを活性化し、結節乳頭核でのヒスタミン放出を増加させます。いずれも覚醒を促進します。また、ノルアドレナリン、セロトニン、グルタミン酸／GABAのバランスを間接的に調節します。アンフェタミンとは異なり、カテコールアミンを顕著には放出させません。",
    "Binds the alpha2-delta subunit of voltage-gated calcium channels, reducing neurotransmitter release.": "電位依存性カルシウムチャネルのα2δサブユニットに結合し、神経伝達物質の放出を減少させます。",
    "Lyrica (pregabalin) binds with high affinity to the alpha 2 -delta site (an auxiliary subunit of voltage-gated calcium channels) in central nervous system tissues. Although the mechanism of action of pregabalin has not been fully elucidated, results with genetically modified mice and with compounds structurally related to pregabalin (such as gabapentin) suggest that binding to the alpha 2 -delta subunit may be involved in pregabalin's anti-nociceptive and antiseizure effects in animals. In animal models of nerve damage, pregabalin has been shown to reduce calcium-dependent release of pro-nociceptive neurotransmitters in the spinal cord, possibly by disrupting alpha 2 -delta containing-calcium channel trafficking and/or reducing calcium currents.": "Lyrica（プレガバリン）は、中枢神経系組織において電位依存性カルシウムチャネルの補助サブユニットであるα2δ部位に高い親和性で結合します。プレガバリンの作用機序は完全には解明されていませんが、遺伝子改変マウスおよびガバペンチンなどの構造類縁化合物を用いた結果から、α2δサブユニットへの結合が動物での侵害受容抑制作用および抗けいれん作用に関与する可能性が示唆されています。神経損傷動物モデルでは、脊髄における侵害受容促進性神経伝達物質のカルシウム依存性放出を減少させました。α2δ含有カルシウムチャネルの輸送を妨げること、および／またはカルシウム電流を減少させることによる可能性があります。",
    "The precise mechanism of action of eszopiclone as a hypnotic is unknown, but its effect is believed to result from its interaction with GABA-receptor complexes at binding domains located close to or allosterically coupled to benzodiazepine receptors. Eszopiclone is a nonbenzodiazepine hypnotic that is a pyrrolopyrazine derivative of the cyclopyrrolone class with a chemical structure unrelated to pyrazolopyrimidines, imidazopyridines, benzodiazepines, barbiturates, or other drugs with known hypnotic properties.": "エスゾピクロンの催眠薬としての正確な作用機序は不明ですが、ベンゾジアゼピン受容体に近接する、またはアロステリックに連関する結合部位でGABA受容体複合体と相互作用することによると考えられています。エスゾピクロンは非ベンゾジアゼピン系催眠薬であり、シクロピロロン系のピロロピラジン誘導体です。ピラゾロピリミジン、イミダゾピリジン、ベンゾジアゼピン、バルビツール酸系など、既知の催眠薬とは化学構造が異なります。",
    "GABA-A Positive Allosteric Modulator (Cyclopyrrolone)": "GABA-A受容体陽性アロステリック調節薬（シクロピロロン系）",
    "A cyclopyrrolone that binds the benzodiazepine site of the GABA-A receptor as a full agonist at that site, potentiating GABA-mediated inhibition. Its binding is unselective across receptors containing the α1, α2, α3 and α5 subunits, so the pharmacology resembles a benzodiazepine's rather than the α1-preferring profile of zolpidem. The active metabolite desmethylzopiclone is a partial agonist with predominantly anxiolytic properties.": "シクロピロロン系薬であり、GABA-A受容体のベンゾジアゼピン結合部位に完全作動薬として結合し、GABAを介する抑制作用を増強します。α1、α2、α3、α5サブユニットを含む受容体に対する結合選択性はなく、α1選択性を示すゾルピデムよりもベンゾジアゼピンに近い薬理プロフィールを持ちます。活性代謝物デスメチルゾピクロンは部分作動薬で、主に抗不安作用を示します。",
    "Alpha-2 adrenoceptor agonist acting presynaptically and postjunctionally in the spinal cord on pain signal transmission.": "α2アドレナリン受容体作動薬です。脊髄でシナプス前およびシナプス後に作用し、痛みの伝達を調節します。",
    "Phosphodiesterase Type 5 (PDE5) Inhibitor": "ホスホジエステラーゼ5型（PDE5）阻害薬",
    "Selectively inhibits phosphodiesterase type 5 (PDE5), preventing degradation of cyclic GMP (cGMP) in smooth muscle. In the corpus cavernosum, sexual stimulation releases nitric oxide, which raises cGMP, causing smooth-muscle relaxation and increased blood flow; by blocking cGMP breakdown, the erectile response is enhanced and prolonged. The same mechanism underlies its use in pulmonary arterial hypertension.": "ホスホジエステラーゼ5型（PDE5）を選択的に阻害し、平滑筋内での環状GMP（cGMP）の分解を妨げます。海綿体では性的刺激により一酸化窒素が放出され、cGMPが増加して平滑筋が弛緩し、血流が増えます。cGMPの分解を阻害することで勃起反応が増強・持続します。肺動脈性肺高血圧症への使用も同じ機序によります。",
    "Proton Pump Inhibitor (PPI)": "プロトンポンプ阻害薬（PPI）",
    "Irreversibly inhibits the hydrogen-potassium ATPase (H⁺/K⁺ ATPase, the proton pump) on the luminal surface of gastric parietal cells. This blocks the final step of acid secretion regardless of the stimulus, producing a profound and long-lasting reduction in gastric acid production. Requires activation in the acidic environment of the parietal cell canaliculus.": "胃壁細胞の管腔側表面にある水素・カリウムATPアーゼ（H⁺/K⁺ ATPase、プロトンポンプ）を不可逆的に阻害します。刺激の種類にかかわらず胃酸分泌の最終段階を遮断し、胃酸産生を強力かつ持続的に抑制します。壁細胞の分泌細管内の酸性環境で活性化される必要があります。",
    "Thyroid Hormone Replacement (T4)": "甲状腺ホルモン補充薬（T4）",
    "Synthetic thyroxine (T4) converted to the more active triiodothyronine (T3) by peripheral deiodinase enzymes. T3 binds nuclear thyroid hormone receptors, modulating gene transcription to raise basal metabolic rate, cardiac output, oxygen consumption, and protein synthesis. Replaces deficient endogenous thyroid hormone in hypothyroidism.": "合成チロキシン（T4）であり、末梢の脱ヨウ素酵素によって、より活性の高いトリヨードチロニン（T3）に変換されます。T3は核内甲状腺ホルモン受容体に結合し、遺伝子転写を調節して基礎代謝率、心拍出量、酸素消費量、タンパク質合成を高めます。甲状腺機能低下症で不足する内因性甲状腺ホルモンを補充します。",
    "Glucocorticoid Receptor Agonist": "糖質コルチコイド受容体作動薬",
    "Binds to intracellular glucocorticoid receptors, which translocate to the nucleus and modulate gene transcription. Upregulates anti-inflammatory proteins (lipocortins, IL-10) and downregulates pro-inflammatory mediators (cytokines, prostaglandins, leukotrienes). Also suppresses immune cell activation and migration. Metabolic effects include increased gluconeogenesis and altered fat distribution.": "細胞内糖質コルチコイド受容体に結合すると、受容体は核内へ移行して遺伝子転写を調節します。抗炎症タンパク質（リポコルチン、IL-10）の発現を増やし、炎症促進メディエーター（サイトカイン、プロスタグランジン、ロイコトリエン）の発現を抑えます。また、免疫細胞の活性化と遊走も抑制します。代謝作用には糖新生の増加や脂肪分布の変化が含まれます。",
    "Serotonin 5-HT3 Receptor Antagonist (Antiemetic)": "セロトニン5-HT3受容体拮抗薬（制吐薬）",
    "Selectively antagonizes serotonin 5-HT3 receptors, ligand-gated cation channels located on vagal afferents in the GI tract and in the chemoreceptor trigger zone (area postrema). Blocking 5-HT3 activation by serotonin released from enterochromaffin cells prevents initiation of the vomiting reflex. Has negligible activity at dopamine, histamine, and muscarinic receptors.": "消化管の迷走神経求心路および化学受容器引金帯（最後野）に存在するリガンド作動性陽イオンチャネル、セロトニン5-HT3受容体を選択的に拮抗します。腸クロム親和性細胞から放出されたセロトニンによる5-HT3受容体活性化を遮断し、嘔吐反射の開始を防ぎます。ドパミン、ヒスタミン、ムスカリン受容体への作用はごくわずかです。",
    "Inhibits type II 5-alpha-reductase, blocking conversion of testosterone to dihydrotestosterone.": "II型5α還元酵素を阻害し、テストステロンからジヒドロテストステロンへの変換を妨げます。",
    "Blocks the sodium-potassium-chloride cotransporter in the kidney's loop of Henle, increasing excretion of sodium, water, and other electrolytes.": "腎臓のヘンレ係蹄にあるナトリウム・カリウム・塩化物共輸送体を阻害し、ナトリウム、水、その他の電解質の排泄を増やします。",
    "Blocks aldosterone receptors in the kidney, increasing sodium and water excretion while retaining potassium.": "腎臓のアルドステロン受容体を遮断し、カリウムを保持しながらナトリウムと水の排泄を増やします。",
    "Spironolactone and its active metabolites are specific pharmacologic antagonists of aldosterone, acting primarily through competitive binding of receptors at the aldosterone-dependent sodium-potassium exchange site in the distal convoluted renal tubule. Spironolactone causes increased amounts of sodium and water to be excreted, while potassium is retained. Spironolactone acts both as a diuretic and as an antihypertensive drug by this mechanism. It may be given alone or with other diuretic agents that act more proximally in the renal tubule.": "スピロノラクトンおよびその活性代謝物は、アルドステロンに対する特異的な薬理学的拮抗薬です。主に腎遠位曲尿細管のアルドステロン依存性ナトリウム・カリウム交換部位にある受容体へ競合的に結合します。この作用によりナトリウムと水の排泄を増やし、カリウムを保持します。この機序によって利尿薬および降圧薬として作用します。単独でも、腎尿細管のより近位部に作用する他の利尿薬と併用してもかまいません。",
    "Inhibits sodium-chloride reabsorption in the kidneys, increasing excretion of sodium and water.": "腎臓でのナトリウム・塩化物再吸収を阻害し、ナトリウムと水の排泄を増やします。",
    "Centrally-Acting Analgesic and Antipyretic": "中枢性鎮痛・解熱薬",
    "Mechanism remains incompletely understood despite widespread use. Weakly inhibits cyclooxygenase, with a relatively greater effect centrally than peripherally, reducing CNS prostaglandin synthesis and producing antipyresis via the hypothalamus. A proposed (but not fully established) additional mechanism involves the metabolite AM404, which may inhibit endocannabinoid (anandamide) reuptake and weakly engage CB1 and TRPV1 receptors; recent evidence also implicates peripheral voltage-gated sodium channel inhibition by AM404. Lacks significant anti-inflammatory activity.": "広く使用されていますが、作用機序は完全には解明されていません。シクロオキシゲナーゼを弱く阻害し、その作用は末梢より中枢で相対的に強く、中枢神経系でのプロスタグランジン合成を減らして視床下部を介した解熱作用をもたらします。追加機序として、代謝物AM404がエンドカンナビノイド（アナンダミド）の再取り込みを阻害し、CB1およびTRPV1受容体に弱く作用する可能性が提案されていますが、確立されてはいません。近年の知見では、AM404による末梢の電位依存性ナトリウムチャネル阻害も示唆されています。顕著な抗炎症作用はありません。",
    "Cyclooxygenase (COX) Inhibitor (NSAID)": "シクロオキシゲナーゼ（COX）阻害薬（NSAID）",
    "Reversibly inhibits cyclooxygenase enzymes COX-1 and COX-2, reducing the synthesis of prostaglandins from arachidonic acid. COX-2 inhibition mediates anti-inflammatory and analgesic effects, while COX-1 inhibition reduces gastric mucosal protection. Central prostaglandin inhibition contributes to antipyretic effects.": "シクロオキシゲナーゼCOX-1およびCOX-2を可逆的に阻害し、アラキドン酸からのプロスタグランジン合成を抑制します。COX-2阻害が抗炎症作用および鎮痛作用をもたらす一方、COX-1阻害は胃粘膜の保護を弱めます。中枢でのプロスタグランジン阻害も解熱作用に寄与します。",
    "Blocks histamine H1 receptors and muscarinic acetylcholine receptors.": "ヒスタミンH1受容体およびムスカリン性アセチルコリン受容体を遮断します。",
    "Histamine H1 Receptor Inverse Agonist (Second-Generation)": "ヒスタミンH1受容体逆作動薬（第二世代）",
    "Selectively acts as an inverse agonist at peripheral histamine H1 receptors with minimal blood-brain barrier penetration. Provides antiallergic and antipruritic effects without significant sedation or cognitive impairment. Reduced CNS penetration is due to P-glycoprotein efflux at the blood-brain barrier.": "末梢ヒスタミンH1受容体に選択的な逆作動薬として作用し、血液脳関門の通過はごくわずかです。顕著な鎮静や認知機能障害を伴わずに、抗アレルギー作用および止痒作用を示します。中枢神経系への移行が少ないのは、血液脳関門でP糖タンパク質により排出されるためです。",
    "Histamine H1 Receptor Inverse Agonist (First-Generation)": "ヒスタミンH1受容体逆作動薬（第一世代）",
    "Acts as an inverse agonist at histamine H1 receptors, reducing constitutive receptor activity and blocking histamine-mediated signaling. Crosses the blood-brain barrier readily, producing sedation, anxiolysis, and antiemetic activity through central H1 blockade. Most also have significant anticholinergic (muscarinic antagonist) activity.": "ヒスタミンH1受容体の逆作動薬として、受容体の恒常的活性を低下させ、ヒスタミンを介するシグナル伝達を遮断します。血液脳関門を通過しやすく、中枢H1受容体遮断を介して鎮静、抗不安、制吐作用を示します。この世代の薬の多くは、顕著な抗コリン作用（ムスカリン受容体拮抗作用）も有します。",
    "Blocks histamine H1 receptors, with weaker blockade of serotonin 5-HT2A receptors.": "ヒスタミンH1受容体を遮断し、セロトニン5-HT2A受容体もより弱く遮断します。",
    "Selective Serotonin Reuptake Inhibitor (SSRI)": "選択的セロトニン再取り込み阻害薬（SSRI）",
    "Selectively inhibits the serotonin transporter (SERT), blocking the reuptake of serotonin (5-HT) from the synaptic cleft into the presynaptic neuron. This increases serotonin availability at postsynaptic receptors. Therapeutic effects typically require 2–4 weeks as presynaptic 5-HT1A autoreceptors desensitize, allowing sustained serotonergic neurotransmission.": "セロトニントランスポーター（SERT）を選択的に阻害し、シナプス間隙からシナプス前ニューロンへのセロトニン（5-HT）再取り込みを妨げます。これにより、シナプス後受容体で利用可能なセロトニンが増加します。シナプス前5-HT1A自己受容体の脱感作が進み、セロトニン神経伝達が持続的に高まるまでに通常2～4週間を要するため、治療効果の発現には時間がかかります。",
    "Blocks the serotonin transporter, increasing serotonin levels in the synapse.": "セロトニントランスポーターを阻害し、シナプス内のセロトニン濃度を高めます。",
    "GABA-A Positive Allosteric Modulator": "GABA-A受容体陽性アロステリック調節薬",
    "Binds the benzodiazepine site of the GABA-A receptor and enhances the inhibitory effect of GABA, increasing the frequency of chloride-channel opening and neuronal hyperpolarization. This produces anxiolytic, sedative, muscle-relaxant, and anticonvulsant effects. It only potentiates GABA already present rather than opening the channel itself, which is why it is comparatively safe in isolated overdose but dangerous combined with other CNS depressants.": "GABA-A受容体のベンゾジアゼピン結合部位に結合し、GABAの抑制作用を増強することで、塩化物チャネルの開口頻度と神経細胞の過分極を高めます。これにより抗不安、鎮静、筋弛緩、抗けいれん作用を示します。この薬自体がチャネルを開くのではなく、存在するGABAの作用を増強します。このため、単独での過剰摂取では比較的安全性が高い一方、他の中枢神経抑制薬との併用は危険です。",
    "Binds the benzodiazepine site of GABA-A receptors, increasing the effect of GABA.": "GABA-A受容体のベンゾジアゼピン結合部位に結合し、GABAの作用を増強します。",
    "GABA-A Positive Allosteric Modulator (Benzodiazepine)": "GABA-A受容体陽性アロステリック調節薬（ベンゾジアゼピン系）",
    "Binds to the benzodiazepine site at the interface of α and γ subunits on GABA-A receptors, acting as a positive allosteric modulator. Enhances the effect of GABA by increasing the frequency of chloride channel opening, leading to neuronal hyperpolarization and reduced excitability. Produces anxiolytic, sedative, hypnotic, anticonvulsant, and muscle relaxant effects.": "GABA-A受容体のαサブユニットとγサブユニットの境界にあるベンゾジアゼピン結合部位に結合し、陽性アロステリック調節薬として作用します。塩化物チャネルの開口頻度を高めてGABAの作用を増強し、神経細胞を過分極させて興奮性を低下させます。抗不安、鎮静、催眠、抗けいれん、筋弛緩作用を示します。",
    "Binds the benzodiazepine site of the GABA-A receptor and potentiates GABA-mediated chloride conductance, increasing neuronal inhibition. High potency and rapid onset give it strong anxiolytic and panic-suppressing effects with marked sedation. It enhances GABA already present rather than directly gating the channel; tolerance and a pronounced withdrawal syndrome develop with sustained use.": "GABA-A受容体のベンゾジアゼピン結合部位に結合し、GABAを介する塩化物イオン透過を増強して神経抑制を強めます。高い力価と速い効き始めにより、強い抗不安作用およびパニック抑制作用を示す一方、顕著な鎮静も生じます。チャネルを直接開くのではなく、存在するGABAの作用を増強します。継続使用により耐性と顕著な離脱症候群が生じます。",
    "Methylphenidate HCl is a central nervous system (CNS) stimulant.": "メチルフェニデート塩酸塩は中枢神経刺激薬です。",
    "Dopamine-Norepinephrine Reuptake Inhibitor": "ドパミン・ノルアドレナリン再取り込み阻害薬",
    "Blocks the dopamine transporter (DAT) and norepinephrine transporter (NET), increasing synaptic dopamine and norepinephrine. Unlike amphetamines, it is a pure reuptake inhibitor: it does not reverse transporter function or release stored monoamines. Preferentially raises catecholamines in the prefrontal cortex and striatum, enhancing attention, working memory, and executive function.": "ドパミントランスポーター（DAT）およびノルアドレナリントランスポーター（NET）を阻害し、シナプス内のドパミンとノルアドレナリンを増加させます。アンフェタミンとは異なり、再取り込み阻害のみを示し、トランスポーターを逆向きに作動させたり、貯蔵されたモノアミンを放出させたりしません。前頭前野および線条体でカテコールアミンを優先的に増加させ、注意、作業記憶、実行機能を高めます。",
    "Blocks norepinephrine and dopamine reuptake into the presynaptic neuron and increases their release into the extraneuronal space.": "シナプス前ニューロンへのノルアドレナリンおよびドパミンの再取り込みを阻害し、神経細胞外への放出を増加させます。",
    "Carried into monoaminergic neurons, where it drives reverse transport of norepinephrine, dopamine, and serotonin through NET, DAT, and SERT. In rat synaptosomes it releases norepinephrine most potently, dopamine close behind, and serotonin about 30× weaker: catecholamine-dominant, but more serotonergic than amphetamine. It also agonizes TAAR1 (modulating its own release) and is a VMAT2 substrate that collapses the vesicular gradient, redistributing stored monoamines for efflux.": "モノアミン作動性ニューロンに取り込まれ、NET、DAT、SERTを介してノルアドレナリン、ドパミン、セロトニンの逆輸送を促します。ラットのシナプトソームでは、ノルアドレナリン放出作用が最も強く、ドパミンがそれに近く、セロトニンへの作用は約30分の1です。カテコールアミン優位ですが、アンフェタミンよりセロトニン作動性が強いです。TAAR1作動薬として自身の放出を調節するほか、VMAT2の基質として小胞内外の濃度勾配を崩し、貯蔵モノアミンを再分配して細胞外への放出を促します。",
    "Monoamine-Releasing Stimulant": "モノアミン放出型精神刺激薬",
    "Methamphetamine acts on the central nervous system mainly as a releasing agent of neurotransmitters such as dopamine, norepinephrine, and serotonin. It also acts as a reuptake inhibitor at certain transporters, keeping neurotransmitters such as norepinephrine in the synapse. Methamphetamine also acts as a reverse transporter at certain transporters, forcing neurotransmitters out of their storage vesicles and making the dopamine transporter work in reverse to expel them into the synaptic cleft, raising monoamine levels. Other known mechanisms by which methamphetamine raises monoamine levels include reducing the expression of dopamine transporters on the cell surface, increasing cytoplasmic monoamine levels by inhibiting monoamine oxidase (MAO) activity, and increasing the activity and expression of tyrosine hydroxylase (TH), the enzyme that synthesizes dopamine.\n\nBesides releasing large amounts of monoamines, methamphetamine is highly lipophilic, which lets it cross the blood-brain barrier relatively quickly and gives it a faster onset than other stimulants. All of this produces feelings of reward, euphoria, and stimulation, followed by an unpleasant offset.": "メタンフェタミンは主に中枢神経系で、ドパミン、ノルアドレナリン、セロトニンなどの神経伝達物質を放出させます。また、一部のトランスポーターでは再取り込みを阻害し、ノルアドレナリンなどをシナプス内に留めます。さらに、一部のトランスポーターを逆向きに作動させて神経伝達物質を貯蔵小胞から押し出し、ドパミントランスポーターも逆向きに働かせてシナプス間隙へ放出させ、モノアミン濃度を高めます。その他の機序として、細胞表面のドパミントランスポーター発現の低下、モノアミン酸化酵素（MAO）活性の阻害による細胞質内モノアミンの増加、ドパミン合成酵素であるチロシン水酸化酵素（TH）の活性および発現の増加が知られています。\n\nモノアミンを大量に放出させるほか、メタンフェタミンは脂溶性が高く、血液脳関門を比較的速く通過するため、他の精神刺激薬より効き始めが速くなります。これらの作用により報酬感、陶酔感、覚醒が生じ、その後に不快な切れ始めが続きます。",
    "Blocks the dopamine (DAT), norepinephrine (NET), and serotonin (SERT) transporters, preventing reuptake and increasing synaptic monoamine levels. Unlike amphetamines, it inhibits reuptake without reversing transporter function or releasing stored neurotransmitters. The rapid onset and short duration of DAT blockade contribute to its high addiction potential. Also blocks voltage-gated sodium channels, producing local anesthetic effects.": "ドパミン（DAT）、ノルアドレナリン（NET）、セロトニン（SERT）の各トランスポーターを阻害して再取り込みを妨げ、シナプス内のモノアミン濃度を高めます。アンフェタミンとは異なり、再取り込みを阻害しますが、トランスポーターを逆向きに作動させたり、貯蔵された神経伝達物質を放出させたりしません。DAT阻害の効き始めが速く持続時間が短いことが、高い依存形成リスクに寄与します。電位依存性ナトリウムチャネルも遮断し、局所麻酔作用を示します。",
    "Full opioid agonist relatively selective for the mu-opioid receptor.": "μオピオイド受容体に比較的選択性の高い完全作動薬です。",
    "Prodrug → Morphine (CYP2D6-Dependent Opioid)": "プロドラッグ → モルヒネ（CYP2D6依存性オピオイド）",
    "Hydrocodone activates mu-opioid receptors, and acetaminophen reduces prostaglandin synthesis in the brain.": "ヒドロコドンはμオピオイド受容体を活性化し、アセトアミノフェンは脳内のプロスタグランジン合成を抑制します。",
    "Activates mu-opioid receptors, reducing pain signaling.": "μオピオイド受容体を活性化し、痛みの伝達を抑制します。",
    "A prodrug metabolized to morphine by cytochrome P450 enzyme CYP2D6. Has very weak intrinsic affinity for μ-opioid receptors; analgesic and antitussive effects depend on conversion to morphine. CYP2D6 polymorphisms strongly affect response: poor metabolizers get little benefit, while ultra-rapid metabolizers may reach dangerous opioid levels.": "シトクロムP450酵素CYP2D6によってモルヒネに代謝されるプロドラッグです。μオピオイド受容体への固有の親和性は非常に弱く、鎮痛作用および鎮咳作用はモルヒネへの変換に依存します。CYP2D6の遺伝子多型は反応に大きく影響し、低代謝型では効果が乏しい一方、超迅速代謝型ではオピオイド濃度が危険な水準に達する可能性があります。",
    "Mu-Opioid Receptor Agonist (Parent-Active)": "μオピオイド受容体作動薬（親化合物自体が活性を持つ）",
    "An agonist at the mu-opioid receptor with weaker kappa and delta activity. The molecule swallowed does most of the work itself, which is what separates it from codeine: CYP2D6 converts a few percent into the more potent oxymorphone, while CYP3A4 converts a much larger share into noroxycodone, which barely crosses into the brain. So CYP2D6 phenotype shifts what oxycodone does far less than it shifts codeine, and CYP3A4 inhibitors move its levels more.": "μオピオイド受容体作動薬であり、κおよびδ受容体への作用はより弱いです。経口摂取された親化合物自体が主に作用する点が、コデインとの違いです。CYP2D6により少量がより強力なオキシモルフォンに変換される一方、より多くがCYP3A4によりノルオキシコドンに変換されます。ノルオキシコドンは脳へほとんど移行しません。そのため、CYP2D6表現型によるオキシコドン作用の変動はコデインより小さく、CYP3A4阻害薬の方がオキシコドン濃度に大きく影響します。",
    "Weak μ-Opioid Agonist and Serotonin-Norepinephrine Reuptake Inhibitor": "弱いμオピオイド受容体作動薬・セロトニン／ノルアドレナリン再取り込み阻害薬",
    "Conzip contains tramadol, an opioid agonist, and an inhibitor of reuptake of norepinephrine and serotonin. Although its mode of action is not completely understood, from animal tests, at least two complementary mechanisms appear applicable: binding of parent and M1 metabolite to μ-opioid receptors and weak inhibition of reuptake of norepinephrine and serotonin. Opioid activity of tramadol is due to both low affinity binding of the parent compound and higher affinity binding of the O-demethylated metabolite M1 to μ-opioid receptors. In animal models, M1 is up to 6 times more potent than tramadol in producing analgesia and 200 times more potent in μ-opioid binding. Tramadol-induced analgesia is only partially antagonized by the opioid antagonist naloxone in several animal tests. The relative contribution of both tramadol and M1 to human analgesia is dependent upon the plasma concentrations of each compound.": "Conzipに含まれるトラマドールは、オピオイド作動薬であり、ノルアドレナリンおよびセロトニンの再取り込み阻害薬でもあります。作用機序は完全には解明されていませんが、動物試験から、親化合物およびM1代謝物のμオピオイド受容体への結合と、ノルアドレナリンおよびセロトニンの弱い再取り込み阻害という、少なくとも二つの相補的機序が考えられます。トラマドールのオピオイド作用は、親化合物の低親和性結合と、O-脱メチル化代謝物M1のより高い親和性結合の両方によります。動物モデルでは、鎮痛作用においてM1はトラマドールの最大6倍、μオピオイド結合では200倍の効力を示します。いくつかの動物試験では、トラマドールによる鎮痛はオピオイド拮抗薬ナロキソンで部分的にしか拮抗されませんでした。ヒトの鎮痛に対するトラマドールとM1それぞれの寄与は、各化合物の血漿中濃度に依存します。",
    "Produces analgesia through a dual mechanism: the parent compound weakly agonizes μ-opioid receptors and inhibits serotonin and norepinephrine reuptake. The active metabolite O-desmethyltramadol (M1), formed by CYP2D6, has roughly 200-fold greater μ-opioid affinity and accounts for most of the opioid analgesia. The combination of opioid and monoaminergic mechanisms provides synergistic analgesia but increases seizure risk and serotonin syndrome potential.": "親化合物がμオピオイド受容体に弱く作用し、セロトニンおよびノルアドレナリンの再取り込みを阻害する二つの機序により鎮痛作用を示します。CYP2D6により生成される活性代謝物O-デスメチルトラマドール（M1）は、μオピオイド受容体への親和性が約200倍高く、オピオイド性鎮痛作用の大部分を担います。オピオイド作用とモノアミン作用の組み合わせは鎮痛を相乗的に高める一方、けいれんリスクおよびセロトニン症候群の可能性も高めます。",
    "Partial μ-Opioid Agonist and κ-Opioid Antagonist": "μオピオイド受容体部分作動薬・κオピオイド受容体拮抗薬",
    "A high-affinity partial agonist at μ-opioid receptors (MOR), producing submaximal receptor activation even at full occupancy. This creates a ceiling effect for respiratory depression while providing effective analgesia and withdrawal relief. Also antagonizes κ-opioid receptors (KOR), which may contribute to antidepressant and anti-dysphoric effects. Slow receptor dissociation contributes to its long duration of action.": "μオピオイド受容体（MOR）に高親和性の部分作動薬であり、受容体を完全に占有しても活性化は最大に達しません。この性質により、呼吸抑制に天井効果をもたらしつつ、鎮痛および離脱症状の軽減を示します。κオピオイド受容体（KOR）も拮抗し、抗うつ作用や不快感の軽減に寄与する可能性があります。受容体からの解離が遅いことが、作用時間の長さに寄与します。",
    "Prodrug of desglymidodrine, a selective peripheral α1-adrenergic agonist: vasoconstriction without central or β-adrenergic action.": "デスグリミドドリンのプロドラッグです。デスグリミドドリンは末梢選択的なα1アドレナリン受容体作動薬で、中枢作用やβアドレナリン受容体作用を伴わずに血管を収縮させます。",
    "Oral midodrine is rapidly absorbed and deglycinated to desglymidodrine, which activates α1-adrenoceptors on arteriolar and venous smooth muscle, raising vascular tone and blood pressure. It does not stimulate cardiac β-adrenoceptors, so pulse rate is essentially unchanged, and it penetrates the CNS poorly. Absolute bioavailability measured as desglymidodrine is 93%, unaffected by food; clearance is ~80% active renal secretion. Neither compound is a monoamine-oxidase substrate.": "経口で服用したミドドリンは速やかに吸収され、脱グリシン化を受けてデスグリミドドリンになります。デスグリミドドリンは細動脈および静脈の平滑筋にあるα1アドレナリン受容体を活性化し、血管緊張と血圧を上昇させます。心臓のβアドレナリン受容体は刺激しないため脈拍数はほぼ変化せず、中枢神経系への移行もわずかです。デスグリミドドリンとして測定した絶対バイオアベイラビリティは93%で、食事の影響を受けません。クリアランスの約80%は腎臓での能動分泌によります。どちらの化合物もモノアミン酸化酵素の基質ではありません。",
    "Prodrug deacetylated to 6-MAM and morphine, both potent μ-opioid receptor (MOR) full agonists.": "プロドラッグであり、脱アセチル化によって6-MAMとモルヒネに変換されます。いずれもμオピオイド受容体（MOR）の強力な完全作動薬です。",
    "Diacetylmorphine itself has low MOR affinity. Its effects come from rapid stepwise deacetylation to 6-monoacetylmorphine (6-MAM, t½ ~6–25 min, a potent MOR full agonist) and then morphine. Both metabolites are active and present simultaneously. The diacetyl groups confer higher lipophilicity than morphine, accelerating blood-brain barrier penetration and accounting for the faster perceived onset after injection. Oral bioavailability is low (~35%) due to extensive first-pass deacetylation.": "ジアセチルモルヒネ自体のMORへの親和性は低いです。その作用は、速やかな段階的脱アセチル化によって6-モノアセチルモルヒネ（6-MAM、半減期約6～25分。強力なMOR完全作動薬）、続いてモルヒネが生じることで発現します。両代謝物は活性を持ち、同時に存在します。ジアセチル基によりモルヒネより脂溶性が高く、血液脳関門の通過が速まるため、注射後の効き始めが速く感じられます。初回通過時に広範な脱アセチル化を受けるため、経口バイオアベイラビリティは低くなります（約35%）。",
    "Nucleoside reverse transcriptase inhibitor (cytidine analog)": "ヌクレオシド系逆転写酵素阻害薬（シチジン類似体）",
    "Two nucleoside/nucleotide reverse transcriptase inhibitors (emtricitabine + tenofovir)": "2種類のヌクレオシド／ヌクレオチド系逆転写酵素阻害薬（エムトリシタビン＋テノホビル）",
    "Selective β3-adrenergic receptor agonist; bladder detrusor relaxation at clinical exposures, brown adipose tissue thermogenesis at higher exposures.": "選択的β3アドレナリン受容体作動薬です。臨床用量域では膀胱排尿筋を弛緩させ、より高い曝露量では褐色脂肪組織の熱産生を促進します。",
    "Selective β3-AR agonist (β1/β2 sparing at approved doses); FDA-approved for overactive bladder via bladder detrusor relaxation. Activates brown adipose tissue thermogenesis and increases energy expenditure at supratherapeutic doses (200 mg). Tmax ~3.5 h; oral bioavailability 29–35% (food-dependent). Moderate CYP2D6 inhibitor: raises plasma levels of metoprolol, digoxin, and other CYP2D6 substrates.": "選択的β3アドレナリン受容体作動薬です（承認用量ではβ1／β2受容体にはほとんど作用しません）。膀胱排尿筋を弛緩させる作用により、過活動膀胱の治療薬としてFDAに承認されています。治療用量を超える用量（200 mg）では褐色脂肪組織の熱産生を活性化し、エネルギー消費を増加させます。Tmaxは約3.5時間、経口バイオアベイラビリティは29～35%です（食事の影響を受けます）。中程度のCYP2D6阻害薬でもあり、メトプロロール、ジゴキシンなどCYP2D6基質の血中濃度を上昇させます。",
    "Centrally acting alpha-2 adrenergic receptor agonist that reduces spasticity by inhibiting excitatory neurotransmitter release and enhancing presynaptic inhibition of motor neurons; may also potentiate the inhibitory neurotransmitter glycine.": "中枢性α2アドレナリン受容体作動薬であり、興奮性神経伝達物質の放出を抑え、運動ニューロンに対するシナプス前抑制を強めることで痙縮を軽減します。また、抑制性のグリシン伝達を増強する可能性もあります。",
    "Thyroid peroxidase inhibitor: blocks the synthesis of new thyroid hormone.": "甲状腺ペルオキシダーゼ阻害薬です。新たな甲状腺ホルモンの合成を阻害します。",
    "Inhibits thyroid peroxidase (TPO)-catalyzed iodination, the step that builds thyroxine and triiodothyronine on thyroglobulin. Depending on the iodide-to-drug ratio the inhibition is transient, while the drug is oxidized, or irreversible, when the enzyme is inactivated. It does not inactivate thyroxine or triiodothyronine already stored in the thyroid or circulating in the blood, and it does not block thyroid hormone taken by mouth or by injection.": "甲状腺ペルオキシダーゼ（TPO）が触媒するヨウ素化を阻害します。この反応はサイログロブリン上でチロキシンとトリヨードチロニンを合成する段階です。ヨウ化物と薬の比率により、薬が酸化されるまでの一過性阻害となる場合と、酵素が不活化されて不可逆的阻害となる場合があります。甲状腺内に貯蔵されている、または血中を循環している既存のチロキシンやトリヨードチロニンを不活化せず、経口または注射で使用した甲状腺ホルモンも阻害しません。",
    "SERM; ER antagonist at hypothalamus/pituitary → disinhibition of LH/FSH secretion → increased endogenous testosterone.": "選択的エストロゲン受容体調節薬（SERM）です。視床下部／下垂体でエストロゲン受容体を遮断し、LH／FSH分泌に対する抑制を解除することで、内因性テストステロンを増加させます。",
    "Trans-isomer (E-isomer) of clomiphene; blocks estrogen receptor at hypothalamus and pituitary, removing negative feedback and raising endogenous LH/FSH/testosterone. Differs from cis-isomer (zuclomiphene) which is a weak ER agonist. CYP2D6 metabolism; Tmax ~2–3 h; t½ ~10 h.": "クロミフェンのトランス異性体（E異性体）です。視床下部および下垂体のエストロゲン受容体を遮断し、負のフィードバックを解除することで、内因性LH／FSH／テストステロンを増加させます。弱いエストロゲン受容体作動薬であるシス異性体（ズクロミフェン）とは異なります。CYP2D6で代謝され、Tmaxは約2～3時間、半減期は約10時間です。",
    "Selective PPARδ agonist (EC50 ~1.2 nM); upregulates fatty acid oxidation genes and increases endurance. NOT a SARM.": "選択的PPARδ作動薬です（EC50：約1.2 nM）。脂肪酸酸化に関わる遺伝子の発現を増加させ、持久力を高めます。SARMではありません。",
    "Potent triple monoamine reuptake inhibitor (dopamine, norepinephrine and serotonin); ~2.5× cocaine potency at DAT. Piperidine-based phenyltropane/nocaine-related stimulant.": "ドパミン、ノルアドレナリン、セロトニンの強力な三重再取り込み阻害薬です。DATに対する効力はコカインの約2.5倍です。ピペリジン骨格を持つフェニルトロパン系／ノカイン関連の精神刺激薬です。",
    "Triple monoamine reuptake inhibitor (dopamine + norepinephrine + serotonin); phenyltropane scaffold.": "ドパミン、ノルアドレナリン、セロトニンの三重再取り込み阻害薬です。フェニルトロパン骨格を持ちます。",
    "Highly DAT-selective reuptake inhibitor (DAT IC50 = 7.6 nM), with a DAT/SERT selectivity ratio over 40× that of cocaine.": "DAT選択性の高い再取り込み阻害薬です（DAT IC50＝7.6 nM）。DAT／SERT選択比はコカインの40倍を超えます。",
    "Substrate-type releasing agent at DAT and NET, weak at SERT. The β-keto analogue of amphetamine.": "DATおよびNETの基質として働く放出薬で、SERTへの作用は弱いです。アンフェタミンのβ-ケト類似体です。",
    "Weak substrate-type releasing agent, NET > DAT. The reduced, β-hydroxy relative of cathinone.": "基質型の弱い放出薬で、NETへの作用がDATより強いです。カチノンの還元型β-ヒドロキシ類縁体です。",
    "DA/NE-releasing stimulant (piperazine class); mechanism based on rodent data only, and human receptor binding data are absent. NOT a cathinone despite the 'bk' prefix.": "ドパミン／ノルアドレナリン放出型の精神刺激薬です（ピペラジン系）。機序の根拠はげっ歯類のデータに限られ、ヒトの受容体結合データはありません。「bk」という接頭辞がありますが、カチノンではありません。",
    "Presumed NMDA receptor antagonist; 2-oxo-arylcyclohexylamine (methoxetamine/MXiPr relative with 2-fluoro substituent replacing 2-methoxy of MXE).": "NMDA受容体拮抗薬と推定されます。2-オキソ-アリールシクロヘキシルアミンであり、メトキセタミン／MXiPrの類縁体です。MXEの2-メトキシ基が2-フルオロ基に置換されています。",
    "NMDA receptor antagonist (arylcyclohexylamine class); possible additional NE/DA reuptake inhibition inferred from structural analogues.": "NMDA受容体拮抗薬です（アリールシクロヘキシルアミン系）。構造類縁体から、ノルアドレナリン／ドパミン再取り込み阻害作用もある可能性が推定されます。",
    "Carbamate sedative-hypnotic; meprobamate-like GABAergic/barbiturate-like CNS depression with fast onset (carbamate chemical class). Mechanism incompletely characterized by modern GABA-A pharmacology.": "カルバメート系の鎮静催眠薬です。メプロバメート様のGABA作動性／バルビツール酸系様の中枢神経抑制作用を示し、効き始めは速いです。現代的なGABA-A薬理学に基づく機序の解明は不十分です。",
    "Presumed high-potency GABA-A BZD-site positive allosteric modulator; loprazolam structural analog. Distinct from flualprazolam.": "高力価のGABA-A受容体ベンゾジアゼピン結合部位陽性アロステリック調節薬と推定されます。ロプラゾラムの構造類縁体であり、フルアルプラゾラムとは別の化合物です。",
    "Nonsteroidal SARM with among the highest AR affinity of characterized SARMs. Tissue-selective for muscle and bone. Investigated as male hormonal contraceptive in rodents due to spermatogenesis suppression. No human efficacy or safety data. Half-life measured in rats only.": "非ステロイド性SARMです。特性が調べられたSARMの中でもアンドロゲン受容体（AR）への親和性が特に高いです。筋肉および骨に対する組織選択性を示します。げっ歯類で精子形成を抑制することから、男性用ホルモン避妊薬として研究されました。ヒトでの有効性・安全性データはありません。半減期はラットでのみ測定されています。",
    "A small-molecule agonist of TrkB, the receptor for brain-derived neurotrophic factor (BDNF), that activates TrkB signaling directly, mimicking BDNF. A synthetic 7,8-DHF derivative with higher potency and longer action than the parent.": "脳由来神経栄養因子（BDNF）の受容体であるTrkBの低分子作動薬で、BDNFを模倣してTrkBシグナルを直接活性化します。合成7,8-DHF誘導体であり、親化合物より効力が高く作用時間が長いです。",
    "Tyr-hGH(177-191): the C-terminal lipolytic fragment of growth hormone with an added N-terminal Tyr. Stimulates lipolysis and inhibits lipogenesis via an HGH-fragment/β3-adrenergic pathway without raising IGF-1 or producing growth effects.": "Tyr-hGH(177-191)：成長ホルモンのC末端脂肪分解断片にN末端チロシンを付加したものです。HGH断片／β3アドレナリン受容体経路を介して脂肪分解を促進し、脂肪生成を抑制します。IGF-1を増加させず、成長作用も生じません。",
    # MDMA / メチレンジオキシメタンフェタミン
    "Serotonin-Predominant Monoamine Releasing Agent and Empathogen":
    "セロトニン優位のモノアミン放出薬・エンパソーゲン",
    # MDMA / メチレンジオキシメタンフェタミン
    "Enters serotonergic, dopaminergic, and noradrenergic nerve terminals via their respective transporters and reverses transporter function to release stored monoamines, with strongest action at SERT. The pronounced serotonin release distinguishes it from amphetamine. It also directly inhibits SERT, DAT, and NET reuptake. Downstream serotonergic signaling stimulates oxytocin release from the hypothalamus, contributing to prosocial and empathogenic effects.":
    "セロトニン、ドパミン、ノルアドレナリン作動性の神経終末にそれぞれのトランスポーターを介して入り込み、トランスポーターの働きを逆転させて貯蔵されたモノアミンを放出させます。作用はSERTで最も強く、この顕著なセロトニン放出がアンフェタミンとの違いです。SERT、DAT、NETによる再取り込みも直接阻害します。下流のセロトニン作動性シグナルは視床下部からのオキシトシン放出を促し、向社会的作用および共感作用に寄与します。",
    # Cocaine / コカイン
    "Triple Monoamine Reuptake Inhibitor":
    "三重モノアミン再取り込み阻害薬",
    # Bupropion / ブプロピオン
    "Weak inhibitor of the neuronal reuptake of norepinephrine and dopamine.":
    "ノルアドレナリンおよびドパミンの神経細胞への再取り込みを弱く阻害します。",
    # Bupropion / ブプロピオン
    "Bupropion binds to and inhibits the norepinephrine transporter (NET) and the dopamine transporter (DAT), inhibiting the reuptake of both monoamines. It also binds to nicotinic acetylcholine receptors as an antagonist. Bupropion is extensively metabolized to hydroxybupropion, threohydrobupropion, and erythrohydrobupropion. By antagonizing nicotinic acetylcholine receptors (particularly the α3β2, α3β4, and α4β2 subtypes), it inhibits the action of acetylcholine, producing deliriant-like effects. It also very weakly antagonizes the α7 nicotinic acetylcholine receptor. This receptor antagonism is likely what causes the hallucinations and vivid dreams some users experience on bupropion.":
    "ブプロピオンはノルアドレナリントランスポーター（NET）およびドパミントランスポーター（DAT）に結合してこれらを阻害し、両モノアミンの再取り込みを抑えます。また、ニコチン性アセチルコリン受容体にも拮抗薬として結合します。ブプロピオンは広範に代謝され、ヒドロキシブプロピオン、トレオヒドロブプロピオン、エリスロヒドロブプロピオンになります。ニコチン性アセチルコリン受容体（特にα3β2、α3β4、α4β2サブタイプ）に拮抗することでアセチルコリンの作用を阻害し、せん妄様作用をもたらします。α7ニコチン性アセチルコリン受容体にもごく弱く拮抗します。一部の使用者がブプロピオンで経験する幻覚や鮮明な夢は、この受容体拮抗作用が原因である可能性が高いと考えられます。",
    # Fentanyl / フェンタニル
    "Fentanyl produces its recreational effects because opioids structurally mimic endogenous endorphins that occur naturally in the body and act on the μ-opioid receptor group. This mimicry produces physical euphoria, analgesia, and anxiety suppression, as endorphins are responsible for reducing pain, inducing sleep, and producing feelings of pleasure.\n\nFentanyl's extreme potency relative to morphine is primarily attributable to its high lipophilicity, which allows it to penetrate the central nervous system more readily than other opioids.":
    "フェンタニルが娯楽目的で求められる作用をもたらすのは、オピオイドが体内に自然に存在する内因性エンドルフィンと構造的に類似し、μオピオイド受容体群に作用するためです。エンドルフィンは痛みを和らげ、眠りを誘い、快感を生み出す役割を担っているため、この模倣によって身体的多幸感、鎮痛、不安の抑制が生じます。\n\nモルヒネと比べてフェンタニルの効力が極めて強いのは、主に脂溶性が高いことによるもので、これにより他のオピオイドよりも容易に中枢神経系へ移行します。",
    # Alcohol / エタノール
    "Non-Selective CNS Depressant (GABAergic/Anti-Glutamatergic)":
    "非選択的中枢神経抑制薬（GABA作動性／抗グルタミン酸作動性）",
    # Alcohol / エタノール
    "Produces CNS depression through multiple mechanisms: positive allosteric modulation of GABA-A receptors, inhibition of NMDA glutamate receptors, enhancement of glycine receptor function, inhibition of voltage-gated calcium channels, and potentiation of 5-HT3 receptors. Acute exposure increases dopamine release in the mesolimbic pathway. Chronic use leads to GABA-A downregulation and NMDA receptor upregulation, causing excitotoxic withdrawal.":
    "複数の機序によって中枢神経抑制をもたらします。具体的には、GABA-A受容体の陽性アロステリック調節、NMDA型グルタミン酸受容体の阻害、グリシン受容体機能の増強、電位依存性カルシウムチャネルの阻害、5-HT3受容体の増強です。急性の曝露では中脳辺縁系経路のドパミン放出が増加します。慢性的な使用はGABA-A受容体の下方制御とNMDA受容体の上方制御を招き、興奮毒性を伴う離脱を引き起こします。",
    # Lisdexamfetamine / リスデキサンフェタミン
    "Prodrug of Dextroamphetamine (Monoamine Releasing Agent)":
    "デキストロアンフェタミンのプロドラッグ（モノアミン放出薬）",
    # Lisdexamfetamine / リスデキサンフェタミン
    "A pharmacologically inactive prodrug cleaved in red blood cells to release dextroamphetamine and L-lysine. Dextroamphetamine then acts as a monoamine releasing agent, reversing the dopamine (DAT) and norepinephrine (NET) transporters, redistributing vesicular stores via VMAT2, and activating TAAR1. The prodrug formulation provides gradual release of active drug, reducing abuse potential and producing smoother pharmacokinetics than immediate-release amphetamine.":
    "それ自体は薬理学的に不活性なプロドラッグで、赤血球内で切断されてデキストロアンフェタミンとL-リシンを放出します。デキストロアンフェタミンはその後モノアミン放出薬として作用し、ドパミントランスポーター（DAT）およびノルアドレナリントランスポーター（NET）を逆向きに働かせ、VMAT2を介して小胞内の貯蔵分を再分配し、TAAR1を活性化します。プロドラッグ製剤であるため活性成分が徐々に放出され、即放性アンフェタミンと比べて乱用の可能性が低く、薬物動態もより緩やかになります。",
    # LSD
    "5-HT2A Partial Agonist (Long Receptor Residence)":
    "5-HT2A受容体部分作動薬（受容体滞留時間が長い）",
    # LSD
    "A partial agonist at 5-HT2A, the receptor whose activation on cortical pyramidal neurons accounts for the psychedelic effect, with additional activity across the serotonin family and at dopamine D2. Its crystal structure explains the duration that dose alone cannot: an extracellular loop folds shut over the bound molecule, so it leaves the receptor slowly and signaling continues long after plasma levels fall. Active at microgram amounts.":
    "5-HT2A受容体の部分作動薬です。皮質の錐体ニューロンにあるこの受容体の活性化が、サイケデリック作用の要因となります。このほか、セロトニン受容体ファミリー全般およびドパミンD2受容体にも作用します。用量だけでは説明できない持続時間は、結晶構造から説明できます。結合した分子の上に細胞外ループが折り重なって蓋をするため、受容体からゆっくりとしか離れず、血漿中濃度が下がった後もシグナル伝達が長く続きます。マイクログラム単位の量で活性を示します。",
    # DMT / ジメチルトリプタミン
    "Serotonin 5-HT2A Agonist and Sigma-1 Receptor Agonist":
    "セロトニン5-HT2A受容体作動薬・シグマ1受容体作動薬",
    # DMT / ジメチルトリプタミン
    "Acts as an agonist at serotonin 5-HT2A receptors (the primary psychedelic mechanism) and also activates sigma-1 receptors, which may modulate ion channels, ER stress responses, and neuroplasticity. Also interacts with trace amine-associated receptors. Rapidly metabolized by monoamine oxidase (MAO), so oral activity requires an MAO inhibitor (as in ayahuasca).":
    "セロトニン5-HT2A受容体の作動薬として作用し（サイケデリック作用の主な機序）、シグマ1受容体も活性化します。シグマ1受容体の活性化は、イオンチャネル、小胞体ストレス応答、神経可塑性を調節する可能性があります。微量アミン関連受容体とも相互作用します。モノアミン酸化酵素（MAO）によって速やかに代謝されるため、経口で活性を示すにはMAO阻害薬が必要です（アヤワスカがその例です）。",
    # Methaqualone / メタカロン
    "GABA-A Positive Allosteric Modulator (Quinazolinone)":
    "GABA-A受容体陽性アロステリック調節薬（キナゾリノン系）",
    # Methaqualone / メタカロン
    "A quinazolinone sedative-hypnotic that acts as a positive allosteric modulator of GABA-A receptors, binding at the transmembrane β(+)/α(–) subunit interface, a site distinct from the benzodiazepine, barbiturate, and neurosteroid sites and overlapping the general-anesthetic (etomidate) site. Potentiation widens the ion-conducting pore and destabilizes the hydrophobic activation gate, enhancing GABAergic inhibition to produce sedative, hypnotic, anxiolytic, and muscle-relaxant effects. Functionality is subtype-dependent.":
    "キナゾリノン系の鎮静催眠薬で、GABA-A受容体の陽性アロステリック調節薬として作用します。結合部位は膜貫通領域のβ(+)/α(–)サブユニット界面にあり、ベンゾジアゼピン、バルビツール酸系、神経ステロイドの各部位とは異なり、全身麻酔薬（エトミデート）の部位と重なっています。この増強作用はイオンを通す孔を広げ、疎水性の活性化ゲートを不安定化させることでGABA作動性の抑制を強め、鎮静、催眠、抗不安、筋弛緩作用をもたらします。作用の現れ方はサブタイプによって異なります。",
    # Amitriptyline / アミトリプチリン、Nortriptyline / ノルトリプチリン、Clomipramine / クロミプラミン、Imipramine / イミプラミン ほか4件
    "Tricyclic Antidepressant (TCA)":
    "三環系抗うつ薬（TCA）",
    # Amitriptyline / アミトリプチリン、Nortriptyline / ノルトリプチリン、Clomipramine / クロミプラミン、Imipramine / イミプラミン ほか4件
    "Inhibits the reuptake of serotonin and norepinephrine by blocking SERT and NET. Unlike SSRIs and SNRIs, TCAs also significantly antagonize histamine H1, muscarinic M1, and α1-adrenergic receptors, which accounts for their sedative, anticholinergic, and orthostatic hypotension side effects. The ratio of serotonin to norepinephrine reuptake inhibition varies between individual TCAs.":
    "SERTおよびNETを遮断し、セロトニンとノルアドレナリンの再取り込みを阻害します。SSRIやSNRIとは異なり、TCAはヒスタミンH1、ムスカリンM1、α1アドレナリン受容体にも顕著に拮抗し、これが鎮静、抗コリン作用、起立性低血圧といった副作用の要因となります。セロトニンとノルアドレナリンの再取り込み阻害の比率は、TCAごとに異なります。",
    # Doxycycline、Minocycline / ミノサイクリン
    "Inhibits bacterial protein synthesis by binding the 30S ribosomal subunit.":
    "細菌の30Sリボソームサブユニットに結合し、タンパク質合成を阻害します。",
    # Creatine Monohydrate
    "Phosphocreatine Energy Buffer; ATP Regeneration Substrate":
    "ホスホクレアチンによるエネルギー緩衝物質・ATP再生の基質",
    # Creatine Monohydrate
    "Creatine enters skeletal muscle and brain via the sodium-dependent creatine transporter (SLC6A8) and is phosphorylated by creatine kinase to phosphocreatine, which rapidly donates a phosphate group to ADP to regenerate ATP during brief high-intensity effort.":
    "クレアチンはナトリウム依存性クレアチントランスポーター（SLC6A8）を介して骨格筋と脳に入り、クレアチンキナーゼによってリン酸化されてホスホクレアチンになります。ホスホクレアチンは、短時間の高強度運動の際にリン酸基をADPへ速やかに渡し、ATPを再生します。",
    # Creatine Monohydrate
    "Creatine is an endogenous molecule that stores high-energy phosphate groups in the form of phosphocreatine (creatine phosphate). During periods of stress or intense physical exertion, phosphocreatine releases energy to help cells maintain function. This is the mechanism underlying the strength increases observed with creatine supplementation, and the same mechanism similarly benefits the brain, skeletal muscle, and liver. The majority of creatine's benefits are produced through this mechanism.":
    "クレアチンは、高エネルギーリン酸基をホスホクレアチン（クレアチンリン酸）の形で蓄える内因性の分子です。ストレス時や激しい身体活動の際には、ホスホクレアチンがエネルギーを放出し、細胞が機能を維持するのを助けます。これがクレアチンの補給でみられる筋力向上の基盤となる機序であり、同じ機序は脳、骨格筋、肝臓にも同様に役立ちます。クレアチンの利点の大部分は、この機序によって生じます。",
    # Ondansetron / オンダンセトロン
    "Ondansetron is a selective 5-HT 3 receptor antagonist. While Ondansetron's mechanism of action has not been fully characterized, it is not a dopamine-receptor antagonist.":
    "オンダンセトロンは選択的5-HT3受容体拮抗薬です。オンダンセトロンの作用機序は完全には明らかにされていませんが、ドパミン受容体拮抗薬ではありません。",
    # Cannabis
    "Cannabinoid Mixture: Partial CB1 Agonism (THC)":
    "カンナビノイドの混合物：CB1受容体部分作動作用（THC）",
    # Cannabis
    "A plant, not a molecule. THC is the partial agonist at CB1 receptors responsible for intoxication; CB1 sits presynaptically throughout the cortex, hippocampus and basal ganglia, where its activation dampens neurotransmitter release. CBD is not intoxicating and behaves as a negative allosteric modulator at CB1, blunting some THC effects. Cultivars differ severalfold in THC:CBD ratio and in the minor cannabinoids and terpenes alongside them, so the same weight of two flowers is not the same exposure.":
    "単一の分子ではなく、植物です。THCはCB1受容体の部分作動薬で、酩酊作用を担います。CB1受容体は皮質、海馬、大脳基底核の全体でシナプス前に存在し、活性化されると神経伝達物質の放出を抑えます。CBDには酩酊作用がなく、CB1受容体の陰性アロステリック調節薬としてふるまい、THCの作用の一部を弱めます。THCとCBDの比率や、それらとともに含まれる微量カンナビノイドおよびテルペンの量は、栽培品種によって数倍の差があります。そのため、2種類の花穂が同じ重さであっても、同じ曝露量にはなりません。",
    # Meloxicam / メロキシカム、Nabumetone / ナブメトン、Etodolac / エトドラク
    "Reversibly inhibits COX-1 and COX-2 enzymes, with greater selectivity for COX-2, reducing prostaglandin production and associated pain and inflammation.":
    "COX-1およびCOX-2を可逆的に阻害し、COX-2への選択性がより高いです。プロスタグランジンの産生を減らし、それに伴う痛みと炎症を抑えます。",
    # Psilocybin / シロシビン
    "Prodrug → Psilocin (5-HT2A Agonist)":
    "プロドラッグ → シロシン（5-HT2A受容体作動薬）",
    # Psilocybin / シロシビン
    "A prodrug rapidly dephosphorylated to psilocin by alkaline phosphatase. Psilocin acts as an agonist at serotonin 5-HT2A receptors (the primary psychedelic target), with additional activity at 5-HT2C, 5-HT1A, and other serotonin subtypes. 5-HT2A activation on cortical pyramidal neurons increases glutamate release and enhances connectivity between brain networks that are normally segregated, producing altered perception and consciousness.":
    "アルカリホスファターゼによって速やかに脱リン酸化され、シロシンになるプロドラッグです。シロシンはセロトニン5-HT2A受容体（サイケデリック作用の主な標的）の作動薬として作用し、5-HT2C、5-HT1A、その他のセロトニン受容体サブタイプにも作用します。皮質の錐体ニューロンで5-HT2A受容体が活性化されると、グルタミン酸の放出が増え、通常は分離している脳内ネットワーク間の結合が強まり、知覚と意識の変容が生じます。",
    # Psilocybin mushrooms
    "Psilocybin-Bearing Fungi → Psilocin (5-HT2A)":
    "シロシビン含有菌類 → シロシン（5-HT2A）",
    # Psilocybin mushrooms
    "Fruiting bodies of Psilocybe and related genera, carrying psilocybin as the main constituent. Alkaline phosphatase dephosphorylates it to psilocin, the molecule that acts at 5-HT2A. Alkaloid content varies severalfold between species, between flushes of one culture, and between the cap and the stem of a single mushroom, so weight is a weak proxy for what a given amount contains. Baeocystin, norbaeocystin and aeruginascin occur alongside it in variable amounts, with unsettled contributions of their own.":
    "シビレタケ属（Psilocybe）および近縁属の子実体で、主成分としてシロシビンを含みます。シロシビンはアルカリホスファターゼによって脱リン酸化され、5-HT2A受容体に作用する分子であるシロシンになります。アルカロイドの含有量は、種の間、同じ培養の発生回の間、さらには1本のキノコの傘と柄の間でも数倍の差があるため、重さは、ある量に含まれる成分の目安としては頼りになりません。ベオシスチン、ノルベオシスチン、エルギナシンもさまざまな量で共存しており、それら自体の寄与はまだ明らかになっていません。",
    # Ibogaine / イボガイン
    "Multimodal Psychoactive Alkaloid":
    "多標的作用型の精神作用アルカロイド",
    # Ibogaine / イボガイン
    "Acts on multiple neurotransmitter systems simultaneously. Its highest-affinity interaction is potent non-competitive antagonism of α3β4 nicotinic acetylcholine receptors, a likely key contributor to its anti-addictive effects. It is also a serotonin transporter inhibitor, a κ-opioid receptor agonist, a moderate-affinity NMDA receptor antagonist, and a sigma (notably sigma-2) ligand. The active metabolite noribogaine has prolonged μ-opioid receptor activity. This complex profile may reduce opioid withdrawal and craving but carries significant cardiac risk via hERG potassium-channel inhibition.":
    "複数の神経伝達物質系に同時に作用します。最も親和性の高い相互作用は、α3β4ニコチン性アセチルコリン受容体に対する強力な非競合的拮抗作用で、これが抗依存作用の重要な要因である可能性が高いとされています。セロトニントランスポーター阻害薬、κオピオイド受容体作動薬、中程度の親和性を持つNMDA受容体拮抗薬、シグマ受容体（特にシグマ2）リガンドでもあります。活性代謝物のノルイボガインは、μオピオイド受容体に対する持続的な活性を持ちます。この複雑な作用特性は、オピオイドの離脱症状と渇望を軽減する可能性がありますが、hERGカリウムチャネルの阻害を介した重大な心臓リスクを伴います。",
    # Cyclobenzaprine / シクロベンザプリン
    "Blocks serotonin 5-HT2A receptors and muscarinic acetylcholine receptors in the central nervous system, reducing muscle spasm activity.":
    "中枢神経系のセロトニン5-HT2A受容体およびムスカリン性アセチルコリン受容体を遮断し、筋痙攣を抑えます。",
    # Lithium / リチウム
    "Mood Stabilizer with Multiple Intracellular Mechanisms":
    "複数の細胞内機序を持つ気分安定薬",
    # Lithium / リチウム
    "Exact mechanism incompletely understood. Inhibits inositol monophosphatase (IMPase), depleting free inositol and dampening phosphoinositide second-messenger signaling. Inhibits glycogen synthase kinase-3β (GSK-3β), influencing neuroplasticity, circadian rhythm, and neuroprotection. Indirectly attenuates NMDA-receptor-mediated glutamate signaling, and also affects protein kinase C, cAMP, and arachidonic acid metabolism.":
    "正確な作用機序は完全には解明されていません。イノシトールモノホスファターゼ（IMPase）を阻害して遊離イノシトールを枯渇させ、ホスホイノシチドのセカンドメッセンジャーシグナルを弱めます。グリコーゲン合成酵素キナーゼ-3β（GSK-3β）を阻害し、神経可塑性、概日リズム、神経保護に影響を与えます。NMDA受容体を介するグルタミン酸シグナルを間接的に弱め、プロテインキナーゼC、cAMP、アラキドン酸代謝にも影響します。",
    # Diclofenac / ジクロフェナク
    "Inhibits cyclooxygenase-1 and cyclooxygenase-2, lowering prostaglandin synthesis in peripheral tissues.":
    "シクロオキシゲナーゼ-1およびシクロオキシゲナーゼ-2を阻害し、末梢組織でのプロスタグランジン合成を低下させます。",
    # Zinc Picolinate / 亜鉛
    "Essential Trace Element: Catalytic, Structural and Regulatory Cofactor (Essential Nutrient)":
    "必須微量元素：触媒・構造・調節の補因子（必須栄養素）",
    # Zinc Picolinate / 亜鉛
    "Zinc's roles fall into three groups. Hundreds of enzymes, among them alcohol dehydrogenase and carbonic anhydrase, need it for catalytic activity; it holds the folded shape of zinc finger proteins, some of them transcription factors such as the vitamin D and retinoic acid receptors, and of copper-zinc superoxide dismutase; and by binding the transcription factor MTF1 it switches on genes such as metallothionein. In the gut, extra zinc induces metallothionein in the lining cells, which binds copper and keeps it from passing into the blood. Zinc acetate treats Wilson disease this way, and the same effect is how long, high zinc intake lowers copper status.":
    "亜鉛の役割は3つに大別されます。第一に、アルコール脱水素酵素や炭酸脱水酵素をはじめとする数百の酵素が、触媒活性に亜鉛を必要とします。第二に、ジンクフィンガータンパク質（ビタミンD受容体やレチノイン酸受容体などの転写因子も含まれます）や、銅・亜鉛スーパーオキシドジスムターゼの折りたたまれた構造を保ちます。第三に、転写因子MTF1に結合することで、メタロチオネインなどの遺伝子の発現を開始させます。腸では、余分な亜鉛が粘膜の細胞にメタロチオネインを誘導し、これが銅と結合して血液中への移行を防ぎます。酢酸亜鉛はこの仕組みでウィルソン病を治療します。また、亜鉛の大量摂取が長く続くと体内の銅の状態が低下するのも、同じ作用によるものです。",
    # Nitrous
    "NMDA Antagonist, Endogenous Opioid Releaser, and GABA Modulator":
    "NMDA受容体拮抗薬・内因性オピオイド放出促進薬・GABA調節薬",
    # Nitrous
    "Produces analgesia and dissociative effects through multiple mechanisms: NMDA receptor antagonism, stimulation of endogenous opioid peptide release, positive modulation of GABA-A receptors, and inhibition of certain potassium channels. Separately, it inactivates vitamin B12 (cobalamin) by irreversibly oxidizing its cobalt ion, which disables methionine synthase and can cause functional B12 deficiency and neurological damage with repeated heavy use.":
    "NMDA受容体拮抗作用、内因性オピオイドペプチドの放出促進、GABA-A受容体の正の調節、特定のカリウムチャネルの阻害という複数の機序によって、鎮痛と解離作用をもたらします。これとは別に、ビタミンB12（コバラミン）のコバルトイオンを不可逆的に酸化して不活化します。これによりメチオニン合成酵素が働かなくなり、大量使用を繰り返すと機能的なB12欠乏と神経障害を引き起こすことがあります。",
    # Nitrous
    "More information: NMDA receptor antagonist drugs\n\nAlthough N2O affects a considerable number of receptors, its anesthetic, hallucinogenic, and euphoric actions are likely mediated primarily or entirely through its action as an NMDA receptor antagonist. NMDA receptors allow electrical signals to pass between neurons in the brain and spinal cord; for a signal to be transmitted, the receptor must be open. Dissociatives close NMDA receptors by blocking them. This disconnection of neurons results in loss of sensation, motor difficulty, and ultimately the well-known \"K-hole\" state.\n\nThe pharmacological mechanism of action of N2O in medicine is not fully understood. However, it has been shown to directly modulate a broad range of receptors, which may play an important role in its many effects. It moderately blocks nACh channels containing the β2 subunit, weakly inhibits AMPA, kainate, GABA-A-rho, and 5-HT3 receptors, and slightly enhances GABA-A and glycine receptors. It has also been shown to activate two-pore-domain K+ channels.":
    "詳細情報：NMDA受容体拮抗薬\n\nN2Oはかなり多くの受容体に影響を与えますが、その麻酔作用、幻覚作用、多幸作用は、主に、あるいは完全に、NMDA受容体拮抗薬としての作用を介している可能性が高いと考えられます。NMDA受容体は、脳と脊髄のニューロン間で電気信号が伝わるようにする受容体で、信号が伝達されるには受容体が開いている必要があります。解離性物質は、NMDA受容体を遮断することで閉じます。このニューロン間の切断によって、感覚の消失、運動の困難、そして最終的にはよく知られた「Kホール」の状態が生じます。\n\n医療におけるN2Oの薬理学的な作用機序は、完全には解明されていません。しかし、幅広い受容体を直接調節することが示されており、これがN2Oの多くの作用に重要な役割を果たしている可能性があります。β2サブユニットを含むnAChチャネルを中程度に遮断し、AMPA、カイニン酸、GABA-A-rho、5-HT3受容体を弱く阻害し、GABA-A受容体とグリシン受容体をわずかに増強します。2ポアドメイン型K+チャネルを活性化することも示されています。",
    # Nicotine / ニコチン
    "Nicotinic Acetylcholine Receptor (nAChR) Agonist":
    "ニコチン性アセチルコリン受容体（nAChR）作動薬",
    # Nicotine / ニコチン
    "Acts as an agonist at nicotinic acetylcholine receptors (nAChRs), ligand-gated ion channels that open in response to acetylcholine. Primary targets include α4β2 nAChRs (high affinity; involved in reward and cognition) and α7 nAChRs (involved in cognitive enhancement). Activation of nAChRs in the ventral tegmental area drives dopamine release in the nucleus accumbens, mediating reinforcing effects and addiction.":
    "アセチルコリンに反応して開くリガンド作動性イオンチャネルである、ニコチン性アセチルコリン受容体（nAChR）の作動薬として作用します。主な標的は、α4β2 nAChR（高親和性で、報酬と認知に関与）とα7 nAChR（認知機能の向上に関与）です。腹側被蓋野のnAChRが活性化されると側坐核でドパミンが放出され、強化作用と依存を媒介します。",
    # Nicotine / ニコチン
    "Nicotine produces its stimulant effects by acting as an agonist at nicotinic acetylcholine receptors, causing the liver to release glucose and the adrenal medulla to release epinephrine.\n\nUpon reaching the brain, nicotine stimulates the release of multiple neurotransmitters and hormones, including acetylcholine, norepinephrine, epinephrine, arginine vasopressin, serotonin, dopamine, and β-endorphin, which are responsible for most of its psychoactive effects.\n\nBy raising acetylcholine levels in the brain, nicotine enhances focus. The release of norepinephrine leads to increased alertness and arousal. At low doses, nicotine enhances the effects of norepinephrine and dopamine, producing the characteristic psychological stimulation. Nicotine also has sedative effects, caused by the release of β-endorphin (which reduces anxiety) and by the enhancement of serotonergic and opioid activity.\n\nOral bioavailability: 20–45%. Intranasal bioavailability: 53%. Transdermal bioavailability: 68%.\n\nFollowing a single dose, nicotine has a half-life of 1–2 hours; its active metabolite cotinine has a half-life of 20 hours. Nicotine and cotinine are further glucuronidated by UGT2B10.":
    "ニコチンは、ニコチン性アセチルコリン受容体の作動薬として作用し、肝臓からブドウ糖を、副腎髄質からアドレナリンを放出させることで、中枢神経刺激作用をもたらします。\n\n脳に到達したニコチンは、アセチルコリン、ノルアドレナリン、アドレナリン、アルギニンバソプレシン、セロトニン、ドパミン、β-エンドルフィンなど、複数の神経伝達物質とホルモンの放出を促します。精神作用の大部分はこれらによるものです。\n\nニコチンは脳内のアセチルコリン濃度を上昇させ、集中力を高めます。ノルアドレナリンの放出は、注意力と覚醒の高まりにつながります。低用量では、ニコチンはノルアドレナリンとドパミンの作用を増強し、特徴的な精神刺激をもたらします。ニコチンには鎮静作用もあり、これは不安を和らげるβ-エンドルフィンの放出と、セロトニン作動性およびオピオイド活性の増強によるものです。\n\n経口バイオアベイラビリティ：20〜45%。経鼻バイオアベイラビリティ：53%。経皮バイオアベイラビリティ：68%。\n\n単回使用後のニコチンの半減期は1〜2時間で、活性代謝物コチニンの半減期は20時間です。ニコチンとコチニンは、さらにUGT2B10によってグルクロン酸抱合を受けます。",
    # Buspirone
    "Partially activates serotonin 5-HT1A receptors and blocks dopamine D2 receptors.":
    "セロトニン5-HT1A受容体を部分的に活性化し、ドパミンD2受容体を遮断します。",
    # Azithromycin
    "Macrolide Antibiotic (Protein Synthesis Inhibitor)":
    "マクロライド系抗菌薬（タンパク質合成阻害薬）",
    # Azithromycin
    "Binds the 50S ribosomal subunit at the polypeptide exit tunnel, blocking translocation of peptidyl-tRNA and thereby inhibiting bacterial protein synthesis. Bacteriostatic at typical concentrations. Has a very long tissue half-life and accumulates within phagocytes, which transport it to sites of infection. Also exhibits anti-inflammatory and immunomodulatory properties.":
    "50Sリボソームサブユニットのポリペプチド出口トンネルに結合し、ペプチジルtRNAの転座を妨げることで、細菌のタンパク質合成を阻害します。一般的な濃度では静菌的に作用します。組織内半減期が非常に長く、食細胞内に蓄積し、食細胞によって感染部位へ運ばれます。抗炎症作用と免疫調節作用も示します。",
    # Magnesium / 水酸化マグネシウム、Polyethylene glycol、Lactulose / ラクツロース
    "Draws water into the colon, softening stool and promoting bowel movements.":
    "大腸に水分を引き込んで便を軟らかくし、排便を促します。",
    # Duloxetine / デュロキセチン
    "Blocks the serotonin and norepinephrine transporters, increasing both neurotransmitters in the synapse.":
    "セロトニントランスポーターおよびノルアドレナリントランスポーターを阻害し、シナプス内の両神経伝達物質を増加させます。",
    # Duloxetine / デュロキセチン
    "Although the exact mechanisms of the antidepressant, central pain inhibitory and anxiolytic actions of duloxetine in humans are unknown, these actions are believed to be related to its potentiation of serotonergic and noradrenergic activity in the CNS.":
    "ヒトにおけるデュロキセチンの抗うつ作用、中枢性の疼痛抑制作用、抗不安作用の正確な機序は不明ですが、これらの作用は、中枢神経系におけるセロトニン作動性およびノルアドレナリン作動性活性の増強に関連すると考えられています。",
    # Metronidazole / メトロニダゾール、Tinidazole / チニダゾール
    "Is reduced inside anaerobic organisms to reactive intermediates that damage their DNA.":
    "嫌気性微生物の内部で還元されて反応性中間体となり、そのDNAを損傷します。",
    # Dextromethorphan / デキストロメトルファン
    "NMDA Antagonist, Sigma-1 Agonist, and Serotonin Reuptake Inhibitor":
    "NMDA受容体拮抗薬・シグマ1受容体作動薬・セロトニン再取り込み阻害薬",
    # Dextromethorphan / デキストロメトルファン
    "Produces dose-dependent effects through multiple targets. At therapeutic antitussive doses, acts primarily as a sigma-1 receptor agonist in brainstem cough centers. At higher (recreational) doses, the metabolite dextrorphan acts as an NMDA antagonist producing dissociative effects. The parent compound also inhibits serotonin reuptake (SERT), a basis for serotonin-syndrome risk with serotonergic drugs, and weakly activates μ-opioid receptors. CYP2D6 polymorphisms significantly affect metabolism and experience.":
    "複数の標的を介して、用量に応じた作用をもたらします。鎮咳のための治療用量では、主に脳幹の咳中枢でシグマ1受容体作動薬として作用します。より高い（娯楽目的の）用量では、代謝物のデキストロルファンがNMDA受容体拮抗薬として作用し、解離作用をもたらします。親化合物はセロトニンの再取り込み（SERT）も阻害し、これがセロトニン作動性薬物との併用によるセロトニン症候群リスクの一因となります。また、μオピオイド受容体を弱く活性化します。CYP2D6の遺伝子多型は、代謝と体験に大きく影響します。",
    # Venlafaxine / ベンラファキシン、Desvenlafaxine / デスベンラファキシン、Milnacipran / ミルナシプラン
    "Serotonin-Norepinephrine Reuptake Inhibitor (SNRI)":
    "セロトニン・ノルアドレナリン再取り込み阻害薬（SNRI）",
    # Venlafaxine / ベンラファキシン、Desvenlafaxine / デスベンラファキシン、Milnacipran / ミルナシプラン
    "Inhibits both the serotonin transporter (SERT) and the norepinephrine transporter (NET), blocking reuptake of both monoamines from the synaptic cleft. At lower doses, serotonin reuptake inhibition predominates; norepinephrine reuptake inhibition becomes more significant at higher doses. This dual mechanism provides antidepressant and analgesic effects.":
    "セロトニントランスポーター（SERT）とノルアドレナリントランスポーター（NET）の両方を阻害し、シナプス間隙からの両モノアミンの再取り込みを妨げます。低用量ではセロトニン再取り込み阻害が優位で、高用量になるとノルアドレナリン再取り込み阻害がより顕著になります。この二重の機序により、抗うつ作用と鎮痛作用を示します。",
    # Aripiprazole / アリピプラゾール
    "Dopamine D2 Partial Agonist and Serotonin Modulator":
    "ドパミンD2受容体部分作動薬・セロトニン調節薬",
    # Aripiprazole / アリピプラゾール
    "A partial agonist at dopamine D2 receptors, acting as a functional antagonist in hyperdopaminergic states (mesolimbic pathway) and a functional agonist in hypodopaminergic states (mesocortical pathway). This 'dopamine stabilizer' mechanism reduces positive symptoms while potentially improving negative symptoms and cognition. Also a partial agonist at 5-HT1A and an antagonist at 5-HT2A receptors.":
    "ドパミンD2受容体の部分作動薬で、ドパミン過剰状態（中脳辺縁系経路）では機能的拮抗薬として、ドパミン低下状態（中脳皮質経路）では機能的作動薬として作用します。この「ドパミン安定化」機序は陽性症状を軽減する一方、陰性症状と認知機能を改善する可能性があります。5-HT1A受容体の部分作動薬、5-HT2A受容体の拮抗薬でもあります。",
    # Cephalexin、Cefdinir / セフジニル、Cefuroxime / セフロキシム、Cefadroxil / セファドロキシル ほか2件
    "Inhibits bacterial cell-wall synthesis by binding penicillin-binding proteins.":
    "ペニシリン結合タンパク質に結合し、細菌の細胞壁合成を阻害します。",
    # Cephalexin
    "Cephalexin is a cephalosporin antibacterial drug.":
    "セファレキシンはセファロスポリン系の抗菌薬です。",
    # Naltrexone / ナルトレキソン
    "Long-Acting Opioid Receptor Antagonist":
    "長時間作用型オピオイド受容体拮抗薬",
    # Naltrexone / ナルトレキソン
    "Acts as a competitive antagonist at μ-, κ-, and δ-opioid receptors with good oral bioavailability and a long duration of action. Blocks the euphoric effects of exogenous opioids. Also used for alcohol use disorder, where it reduces alcohol-induced dopamine release and craving through opioid-system modulation.":
    "μ、κ、δオピオイド受容体の競合的拮抗薬として作用し、経口バイオアベイラビリティは良好で、作用持続時間が長いです。外因性オピオイドの多幸作用を遮断します。アルコール使用障害にも用いられ、オピオイド系の調節を介して、アルコールによるドパミン放出と渇望を軽減します。",
    # Vitamin B12 / シアノコバラミン
    "Cofactor for Methionine Synthase and Methylmalonyl-CoA Mutase (Essential Nutrient)":
    "メチオニン合成酵素およびメチルマロニルCoAムターゼの補因子（必須栄養素）",
    # Vitamin B12 / シアノコバラミン
    "Vitamin B12 (cobalamin) is a cofactor of two human enzymes: methionine synthase uses methylcobalamin to turn homocysteine into methionine, and L-methylmalonyl-CoA mutase uses adenosylcobalamin to turn methylmalonyl-CoA into succinyl-CoA. Cyanocobalamin and hydroxocobalamin act only after conversion to those forms: in a stable-isotope study swallowed cyanocobalamin was completely converted to methylcobalamin, and in vitro the MMACHC protein strips the upper ligand from cyano-, methyl- and adenosylcobalamin before the cofactors are rebuilt. Small amounts are absorbed bound to intrinsic factor in the ileum, and up to about 1% of a large dose without it. Transcobalamin II delivers it to tissues.":
    "ビタミンB12（コバラミン）は、ヒトの2つの酵素の補因子です。メチオニン合成酵素はメチルコバラミンを使ってホモシステインをメチオニンに変え、L-メチルマロニルCoAムターゼはアデノシルコバラミンを使ってメチルマロニルCoAをスクシニルCoAに変えます。シアノコバラミンとヒドロキソコバラミンは、これらの型に変換されて初めて作用します。安定同位体を用いた研究では、経口で摂取したシアノコバラミンが完全にメチルコバラミンへ変換されました。またin vitroでは、補因子が再構築される前に、MMACHCタンパク質がシアノコバラミン、メチルコバラミン、アデノシルコバラミンから上方配位子を取り除きます。少量であれば内因子と結合した形で回腸から吸収され、大量に摂取した場合は最大約1%が内因子なしで吸収されます。組織へはトランスコバラミンIIによって運ばれます。",
    # Amoxicillin
    "β-Lactam Antibiotic (Cell Wall Synthesis Inhibitor)":
    "β-ラクタム系抗菌薬（細胞壁合成阻害薬）",
    # Amoxicillin
    "Binds penicillin-binding proteins (PBPs) on the bacterial cytoplasmic membrane, inhibiting transpeptidation, the final cross-linking step of peptidoglycan (cell wall) synthesis. The weakened cell wall undergoes osmotic lysis, producing bactericidal killing of susceptible organisms. Inactivated by bacterial β-lactamases, which is overcome by combining with the β-lactamase inhibitor clavulanate.":
    "細菌の細胞質膜上にあるペニシリン結合タンパク質（PBP）に結合し、ペプチドグリカン（細胞壁）合成の最終的な架橋段階であるペプチド転移反応を阻害します。弱くなった細胞壁は浸透圧による溶解を起こし、感受性菌に対して殺菌的に作用します。細菌のβ-ラクタマーゼによって不活化されますが、β-ラクタマーゼ阻害薬であるクラブラン酸との併用によってこれを克服できます。",
    # Scopolamine / スコポラミン
    "Belladonna alkaloid acting as a competitive inhibitor at postganglionic muscarinic acetylcholine receptor sites.":
    "ベラドンナアルカロイドで、節後ムスカリン性アセチルコリン受容体部位で競合的阻害薬として作用します。",
    # Pantoprazole / パントプラゾール
    "Irreversibly inhibits the proton pump in stomach parietal cells, reducing acid secretion.":
    "胃の壁細胞にあるプロトンポンプを不可逆的に阻害し、胃酸分泌を減少させます。",
    # THC / テトラヒドロカンナビノール
    "Cannabinoid CB1 Partial Agonist":
    "カンナビノイドCB1受容体部分作動薬",
    # THC / テトラヒドロカンナビノール
    "A partial agonist at central cannabinoid CB1 receptors, mimicking the endogenous cannabinoid anandamide. CB1 receptors sit presynaptically on GABAergic and glutamatergic terminals; their activation suppresses neurotransmitter release via retrograde endocannabinoid-like signaling, modulating synaptic plasticity, pain, appetite, memory consolidation, and motor coordination. Also a weak partial agonist at CB2 receptors.":
    "中枢のカンナビノイドCB1受容体の部分作動薬で、内因性カンナビノイドのアナンダミドを模倣します。CB1受容体は、GABA作動性およびグルタミン酸作動性の神経終末のシナプス前に存在します。その活性化は、逆行性エンドカンナビノイド様のシグナル伝達を介して神経伝達物質の放出を抑制し、シナプス可塑性、痛み、食欲、記憶の固定、運動協調を調節します。CB2受容体の弱い部分作動薬でもあります。",
    # Ciprofloxacin / シプロフロキサシン
    "Inhibits bacterial DNA gyrase and topoisomerase IV, blocking DNA replication.":
    "細菌のDNAジャイレースおよびトポイソメラーゼIVを阻害し、DNA複製を遮断します。",
    # Ciprofloxacin / シプロフロキサシン
    "The bactericidal action of Ciprofloxacin results from inhibition of the enzymes topoisomerase II (DNA gyrase) and topoisomerase IV (both Type II topoisomerases), which are required for bacterial DNA replication, transcription, repair, and recombination.":
    "シプロフロキサシンの殺菌作用は、トポイソメラーゼII（DNAジャイレース）およびトポイソメラーゼIV（いずれもII型トポイソメラーゼ）の阻害によるものです。これらの酵素は、細菌のDNAの複製、転写、修復、組換えに必要です。",
    # Quinine / キニーネ
    "Quinine is an antimalarial agent.":
    "キニーネは抗マラリア薬です。",
    # Atomoxetine / アトモキセチン
    "Selective inhibitor of the presynaptic norepinephrine transporter.":
    "シナプス前ノルアドレナリントランスポーターの選択的阻害薬です。",
    # Lamotrigine / ラモトリギン
    "Proposed to act on neuronal voltage-gated sodium channels.":
    "神経細胞の電位依存性ナトリウムチャネルに作用すると考えられています。",
    # Pentobarbital / ペントバルビタール、Thiopental、Phenobarbital / フェノバルビタール、Secobarbital / セコバルビタール ほか1件
    "GABA-A Positive Allosteric Modulator (Barbiturate)":
    "GABA-A受容体陽性アロステリック調節薬（バルビツール酸系）",
    # Pentobarbital / ペントバルビタール、Thiopental、Phenobarbital / フェノバルビタール、Secobarbital / セコバルビタール ほか1件
    "Binds to a distinct site on the GABA-A receptor, acting as a positive allosteric modulator that increases the duration of chloride channel opening (unlike benzodiazepines which increase frequency). At higher concentrations, can directly activate GABA-A receptors even without GABA, accounting for their greater overdose lethality. Also inhibits AMPA/kainate glutamate receptors.":
    "GABA-A受容体の固有の部位に結合し、塩化物チャネルの開口時間を延長する陽性アロステリック調節薬として作用します（開口頻度を高めるベンゾジアゼピンとは異なります）。高濃度ではGABAが存在しなくてもGABA-A受容体を直接活性化することがあり、これが過剰摂取時の致死性がより高い理由です。AMPA／カイニン酸型グルタミン酸受容体も阻害します。",
    # Mephedrone / メフェドロン、3-MMC / 3-メチルメタカチノン、3-Chloromethcathinone、Methylone / メチロン ほか7件
    "Non-selective Monoamine Releaser (Substituted Cathinone)":
    "非選択的モノアミン放出薬（置換カチノン系）",
    # Mephedrone / メフェドロン、3-MMC / 3-メチルメタカチノン、3-Chloromethcathinone、Methylone / メチロン ほか7件
    "A β-keto amphetamine that enters dopamine, norepinephrine, and serotonin nerve terminals through their transporters (DAT/NET/SERT) and reverses them, releasing all three monoamines. The dopamine-to-serotonin release ratio sets the character: balanced (e.g. mephedrone) is entactogenic-stimulant, dopamine-dominant is more purely stimulating.":
    "β-ケトアンフェタミンの一種で、ドパミン、ノルアドレナリン、セロトニンの神経終末にそれぞれのトランスポーター（DAT／NET／SERT）を介して入り込み、これらを逆向きに働かせて3種類のモノアミンすべてを放出させます。作用の性質はドパミンとセロトニンの放出比によって決まり、均衡型（メフェドロンなど）はエンタクトゲン様かつ刺激性で、ドパミン優位型はより純粋な刺激作用を示します。",
    # Pseudoephedrine / プソイドエフェドリン
    "Releases noradrenaline from nerve endings and activates adrenergic receptors, narrowing blood vessels in the nasal lining.":
    "神経終末からノルアドレナリンを放出させ、アドレナリン受容体を活性化して、鼻粘膜の血管を収縮させます。",
    # Pseudoephedrine / プソイドエフェドリン
    "Pseudoephedrine is a sympathomimetic amine with a mixed direct and indirect mechanism of action. It indirectly stimulates α-adrenergic receptors by causing the release of endogenous norepinephrine from neuronal granules, and it directly stimulates β-adrenergic receptors. It increases catecholamine activity at α, β1, and β2 adrenergic receptors.\n\nIt is very similar to ephedrine but considerably weaker, and less able to cause tachycardia or raise systolic blood pressure. Its central effects are weaker than those of amphetamine, while its peripheral effects resemble those of adrenaline.":
    "プソイドエフェドリンは、直接作用と間接作用の両方の機序を持つ交感神経刺激性アミンです。神経細胞の顆粒から内因性ノルアドレナリンを放出させることでαアドレナリン受容体を間接的に刺激し、βアドレナリン受容体を直接刺激します。α、β1、β2アドレナリン受容体におけるカテコールアミンの活性を高めます。\n\nエフェドリンと非常によく似ていますが、作用はかなり弱く、頻脈や収縮期血圧の上昇を起こしにくいです。中枢作用はアンフェタミンより弱く、末梢作用はアドレナリンに似ています。",
    # Oxytocin / オキシトシン
    "Oxytocin receptor (OXTR) agonist.":
    "オキシトシン受容体（OXTR）作動薬です。",
    # Oxytocin / オキシトシン
    "Cyclic nonapeptide neurohypophyseal hormone (disulfide-bridged, C-amide). OXTR agonism drives uterine contraction and milk letdown peripherally and, via intranasal delivery, social/bonding effects in the CNS.":
    "環状ノナペプチドの下垂体後葉ホルモンです（ジスルフィド架橋、C末端アミド）。OXTRの活性化は、末梢では子宮収縮と射乳を引き起こし、経鼻で使用した場合は中枢神経系で社会性や絆の形成に関わる作用をもたらします。",
    # Mescaline / メスカリン
    "Mescaline acts similarly to other psychedelics. It binds to and activates the serotonin 5-HT2A receptor with high affinity. How activation of the 5-HT2A receptor produces a psychedelic state is not fully understood, but it likely involves excitation of neurons in the prefrontal cortex. Mescaline is also known to bind to and activate the serotonin 5-HT2C receptor.":
    "メスカリンは他のサイケデリックと同様に作用し、セロトニン5-HT2A受容体に高い親和性で結合して活性化します。5-HT2A受容体の活性化がどのようにサイケデリック状態をもたらすのかは完全には解明されていませんが、前頭前野のニューロンの興奮が関与している可能性が高いと考えられます。メスカリンは、セロトニン5-HT2C受容体にも結合して活性化することが知られています。",
    # Olanzapine / オランザピン
    "Blocks dopamine D2 and serotonin 5-HT2A receptors, with additional antagonism at other dopamine, serotonin, histamine, muscarinic, and alpha-1 adrenergic receptors.":
    "ドパミンD2受容体およびセロトニン5-HT2A受容体を遮断し、その他のドパミン、セロトニン、ヒスタミン、ムスカリン、α1アドレナリン受容体にも拮抗します。",
    # Olanzapine / オランザピン
    "Olanzapine antagonizes dopamine D2 and serotonin 5-HT2A receptors, with additional antagonism at histamine H1, muscarinic acetylcholine, and alpha-1 adrenergic receptors. Its H1 and muscarinic activity accounts for sedation and dry mouth, and its H1 and 5-HT2C activity for appetite and weight change. Compared with typical antipsychotics it produces less extrapyramidal motor disturbance and less tardive dyskinesia.":
    "オランザピンは、ドパミンD2受容体およびセロトニン5-HT2A受容体に拮抗し、ヒスタミンH1、ムスカリン性アセチルコリン、α1アドレナリン受容体にも拮抗します。鎮静と口渇はH1およびムスカリン受容体への作用によるもので、食欲と体重の変化はH1および5-HT2C受容体への作用によるものです。定型抗精神病薬と比べて、錐体外路系の運動障害と遅発性ジスキネジアが少ないです。",
    # Naloxone / ナロキソン
    "Competitive μ-Opioid Receptor Antagonist (Short-Acting)":
    "競合的μオピオイド受容体拮抗薬（短時間作用型）",
    # Naloxone / ナロキソン
    "Acts as a competitive antagonist at μ-opioid receptors (MOR), with lower affinity for κ and δ receptors. Rapidly displaces opioid agonists from MOR, reversing respiratory depression, sedation, and analgesia. Has poor oral bioavailability due to extensive first-pass metabolism, necessitating parenteral or intranasal administration. The short duration of action (30-90 minutes) may require repeat dosing for long-acting opioids.":
    "μオピオイド受容体（MOR）の競合的拮抗薬として作用し、κおよびδ受容体への親和性はより低いです。オピオイド作動薬をMORから速やかに追い出し、呼吸抑制、鎮静、鎮痛を解除します。初回通過代謝が広範なため経口バイオアベイラビリティは低く、非経口または経鼻で使用する必要があります。作用持続時間が短い（30〜90分）ため、長時間作用型オピオイドに対しては繰り返しの使用が必要になることがあります。",
    # Methocarbamol / メトカルバモール、Metaxalone
    "Depresses central nervous system activity; its molecular target is not established.":
    "中枢神経系の活動を抑制します。分子標的は確立されていません。",
    # Risperidone / リスペリドン
    "Blocks serotonin 5-HT2A and dopamine D2 receptors.":
    "セロトニン5-HT2A受容体およびドパミンD2受容体を遮断します。",
    # 2C-B、4-HO-MET、Psilocin / シロシン、4-AcO-DMT ほか16件
    "Serotonin 5-HT2A Receptor Agonist (Classical Psychedelic)":
    "セロトニン5-HT2A受容体作動薬（古典的サイケデリック）",
    # 2C-B、4-HO-MET、Psilocin / シロシン、4-AcO-DMT ほか16件
    "Primarily acts as an agonist or partial agonist at serotonin 5-HT2A receptors, particularly on layer V pyramidal neurons in the prefrontal cortex. 5-HT2A activation increases glutamate release and enhances cortical excitability, leading to altered perception, cognition, and consciousness. Most classical psychedelics also interact with 5-HT2C, 5-HT1A, and other serotonin receptor subtypes.":
    "主にセロトニン5-HT2A受容体の作動薬または部分作動薬として、特に前頭前野の第V層錐体ニューロン上の受容体に作用します。5-HT2A受容体の活性化はグルタミン酸の放出を増やして皮質の興奮性を高め、知覚、認知、意識の変容をもたらします。古典的サイケデリックの多くは、5-HT2C、5-HT1A、その他のセロトニン受容体サブタイプとも相互作用します。",
    # Nitrofurantoin / ニトロフラントイン
    "Forms reactive intermediates inside susceptible bacteria that damage ribosomal proteins and block protein, DNA, RNA, and cell-wall synthesis.":
    "感受性菌の内部で反応性中間体を生成し、リボソームタンパク質を損傷して、タンパク質、DNA、RNA、細胞壁の合成を阻害します。",
    # Mupirocin / ムピロシン
    "Mupirocin is an antibacterial drug.":
    "ムピロシンは抗菌薬です。",
    # Somatropin recombinant
    "Growth hormone acting at growth hormone receptors directly and through local or systemic IGF-1.":
    "成長ホルモンで、成長ホルモン受容体に直接作用するほか、局所または全身のIGF-1を介して作用します。",
    # 7-Hydroxymitragynine
    "μ-Opioid Receptor Agonist (Kratom Alkaloid)":
    "μオピオイド受容体作動薬（クラトムアルカロイド）",
    # 7-Hydroxymitragynine
    "Activates μ-opioid receptors, producing analgesia, euphoria, respiratory depression and slowed gastrointestinal transit. It is also what mitragynine becomes: CYP3A isoforms convert mitragynine to 7-OH, and the brain concentrations reached that way account for most or all of mitragynine's opioid-mediated analgesia, while mitragynine itself accumulates far above its own binding affinity without appearing to activate the receptor directly (Kruegel et al.). So kratom's opioid effect runs through a conversion step, and depends on CYP3A activity; 7-OH taken directly does not. In the leaf it is a trace alkaloid: under 0.05% of dry mass, against mitragynine's 1–2%.":
    "μオピオイド受容体を活性化し、鎮痛、多幸感、呼吸抑制、消化管通過の遅延をもたらします。ミトラギニンが体内で変化して生じる物質でもあります。CYP3Aアイソフォームはミトラギニンを7-OHに変換し、こうして到達する脳内濃度が、ミトラギニンのオピオイド性鎮痛の大部分またはすべてを説明します。一方、ミトラギニン自体は自らの結合親和性をはるかに上回る濃度まで蓄積しますが、受容体を直接活性化しているようにはみえません（Kruegelら）。つまり、クラトムのオピオイド作用は変換の段階を経るためCYP3A活性に左右されますが、7-OHを直接摂取した場合はそうではありません。葉の中では微量アルカロイドで、ミトラギニンが乾燥重量の1〜2%であるのに対し、0.05%未満です。",
    # Buprenorphine / ブプレノルフィン
    "Buprenorphine is a partial agonist at the mu-opioid receptor and an antagonist at the kappaopioid receptors, an agonist at delta-opioid receptors, and a partial agonist at ORL-1 (nociceptin) receptors. The contributions of these actions to its analgesic profile are unclear.":
    "ブプレノルフィンは、μオピオイド受容体の部分作動薬、κオピオイド受容体の拮抗薬、δオピオイド受容体の作動薬、ORL-1（ノシセプチン）受容体の部分作動薬です。これらの作用が鎮痛特性にどのように寄与しているかは明らかではありません。",
    # Citalopram / エスシタロプラム
    "The mechanism of antidepressant action of escitalopram, the S-enantiomer of racemic citalopram, is presumed to be linked to potentiation of serotonergic activity in the central nervous system (CNS) resulting from its inhibition of CNS neuronal reuptake of serotonin (5-HT).":
    "ラセミ体であるシタロプラムのS体、エスシタロプラムの抗うつ作用の機序は、中枢神経系（CNS）の神経細胞によるセロトニン（5-HT）再取り込みを阻害し、CNSのセロトニン作動性活性を増強することに関連すると推定されています。",
    # Haloperidol / ハロペリドール
    "Blocks central dopamine D2 receptors, and alpha-1 adrenergic receptors with lower affinity.":
    "中枢のドパミンD2受容体を遮断し、より低い親和性でα1アドレナリン受容体も遮断します。",
    # Haloperidol / ハロペリドール
    "As a typical antipsychotic, haloperidol has a highly diverse pharmacological profile. It acts primarily as an antagonist at dopamine D receptors and also as an inverse agonist at D receptors. Haloperidol is similarly an antagonist at serotonin 5-HT receptors, though this action is less pronounced than that of quetiapine. Unlike many antipsychotics, haloperidol has little affinity for muscarinic acetylcholine receptors or histamine receptors, and therefore less commonly causes sedation, weight gain, or hypotension.":
    "定型抗精神病薬であるハロペリドールは、非常に多様な薬理学的特性を持ちます。主にドパミンD受容体の拮抗薬として作用し、D受容体の逆作動薬としても作用します。同様にセロトニン5-HT受容体の拮抗薬でもありますが、この作用はクエチアピンほど顕著ではありません。多くの抗精神病薬とは異なり、ムスカリン性アセチルコリン受容体やヒスタミン受容体への親和性がほとんどないため、鎮静、体重増加、低血圧を起こすことは比較的少ないです。",
    # Celecoxib / セレコキシブ
    "Inhibits prostaglandin synthesis primarily through cyclooxygenase-2, sparing cyclooxygenase-1 at concentrations reached in humans.":
    "主にシクロオキシゲナーゼ-2を介してプロスタグランジン合成を阻害します。ヒトで到達する濃度では、シクロオキシゲナーゼ-1にはほとんど影響しません。",
    # Methadone
    "Mu-opioid receptor agonist that also antagonizes the NMDA receptor.":
    "μオピオイド受容体作動薬で、NMDA受容体にも拮抗します。",
    # Tizanidine / チザニジン
    "Short-acting central alpha-2 agonist, structurally a short-duration clonidine analogue. Extensively metabolized by hepatic CYP1A2 to inactive metabolites, so CYP1A2 inhibitors (e.g. fluvoxamine, ciprofloxacin) markedly raise tizanidine exposure and are contraindicated.":
    "短時間作用型の中枢性α2受容体作動薬で、構造的には作用時間の短いクロニジン類似体です。肝臓のCYP1A2によって広範に代謝されて不活性代謝物になるため、CYP1A2阻害薬（フルボキサミン、シプロフロキサシンなど）はチザニジンの曝露量を著しく増加させ、併用禁忌とされています。",
    # CBD
    "Multimodal Modulator (Non-Intoxicating Cannabinoid)":
    "多標的作用型調節薬（酩酊作用のないカンナビノイド）",
    # CBD
    "Does not directly activate CB1 or CB2 receptors at physiological concentrations. Acts as a negative allosteric modulator of CB1, reducing the efficacy of orthosteric agonists such as THC and 2-AG. Agonist at 5-HT1A (anxiolytic), TRPV1 vanilloid channels (analgesic/antipsychotic-linked), and PPARγ nuclear receptors (anti-inflammatory). Inhibits fatty acid amide hydrolase (FAAH), raising endogenous anandamide. Antagonizes the orphan receptor GPR55.":
    "生理的濃度では、CB1受容体やCB2受容体を直接活性化しません。CB1受容体の陰性アロステリック調節薬として作用し、THCや2-AGなどのオルソステリック作動薬の有効性を低下させます。5-HT1A受容体（抗不安）、TRPV1バニロイドチャネル（鎮痛／抗精神病作用に関連）、PPARγ核内受容体（抗炎症）の作動薬です。脂肪酸アミド加水分解酵素（FAAH）を阻害し、内因性アナンダミドを増加させます。オーファン受容体GPR55に拮抗します。",
    # Famotidine / ファモチジン、Ranitidine / ラニチジン、Cimetidine / シメチジン
    "Blocks histamine H2 receptors on stomach parietal cells, reducing acid secretion.":
    "胃の壁細胞にあるヒスタミンH2受容体を遮断し、胃酸分泌を減少させます。",
    # Ezetimibe / エゼチミブ
    "Blocks cholesterol absorption in the small intestine, lowering blood cholesterol levels.":
    "小腸でのコレステロール吸収を遮断し、血中コレステロール値を低下させます。",
    # Chlorpromazine、Droperidol / ドロペリドール、Fluphenazine、Trifluoperazine / トリフルオペラジン ほか5件
    "Dopamine D2 Receptor Antagonist (First-Generation Antipsychotic)":
    "ドパミンD2受容体拮抗薬（第一世代抗精神病薬）",
    # Chlorpromazine、Droperidol / ドロペリドール、Fluphenazine、Trifluoperazine / トリフルオペラジン ほか5件
    "Blocks dopamine D2 receptors in the mesolimbic pathway, reducing dopaminergic neurotransmission associated with positive psychotic symptoms. Also blocks D2 receptors in the nigrostriatal pathway (causing extrapyramidal symptoms), tuberoinfundibular pathway (causing hyperprolactinemia), and mesocortical pathway. Most also antagonize histamine H1, muscarinic, and α1-adrenergic receptors to varying degrees.":
    "中脳辺縁系経路のドパミンD2受容体を遮断し、精神病の陽性症状に関連するドパミン神経伝達を低下させます。黒質線条体経路（錐体外路症状の原因）、漏斗下垂体経路（高プロラクチン血症の原因）、中脳皮質経路のD2受容体も遮断します。多くの薬は、程度の差はあるものの、ヒスタミンH1、ムスカリン、α1アドレナリン受容体にも拮抗します。",
    # Clopidogrel / クロピドグレル、Prasugrel / プラスグレル
    "Irreversibly blocks the P2Y12 receptor on platelets, reducing platelet activation and aggregation.":
    "血小板のP2Y12受容体を不可逆的に遮断し、血小板の活性化と凝集を抑えます。",
    # Tadalafil / タダラフィル
    "Selectively inhibits PDE5, preventing degradation of cGMP in smooth muscle. Has a substantially longer half-life than sildenafil, permitting daily dosing and a wider window of efficacy. Also weakly inhibits PDE11, though the clinical significance is unclear.":
    "PDE5を選択的に阻害し、平滑筋内でのcGMPの分解を妨げます。シルデナフィルより半減期が大幅に長く、1日1回の服用が可能で、効果が得られる時間の幅も広くなります。PDE11も弱く阻害しますが、臨床的意義は明らかではありません。",
    # Baclofen / バクロフェン
    "Selective GABA-B Receptor Agonist":
    "選択的GABA-B受容体作動薬",
    # Baclofen / バクロフェン
    "Selectively activates GABA-B receptors, Gi/Go-coupled GPCRs that lower neuronal excitability by opening potassium channels and inhibiting voltage-gated calcium channels. Produces antispasticity/muscle relaxation by reducing excitatory transmission at spinal motoneurons. Unlike benzodiazepines and barbiturates, has no action at GABA-A receptors.":
    "Gi／Go共役型GPCRであるGABA-B受容体を選択的に活性化し、カリウムチャネルを開いて電位依存性カルシウムチャネルを阻害することで、神経細胞の興奮性を低下させます。脊髄運動ニューロンへの興奮性伝達を減らし、抗痙縮作用と筋弛緩作用をもたらします。ベンゾジアゼピンやバルビツール酸系とは異なり、GABA-A受容体には作用しません。",
    # Clindamycin / クリンダマイシン
    "Binds the bacterial 50S ribosomal subunit, blocking protein synthesis.":
    "細菌の50Sリボソームサブユニットに結合し、タンパク質合成を阻害します。",
    # Guanfacine / グアンファシン
    "Activates central alpha-2A adrenergic receptors, reducing sympathetic outflow from the brain and lowering heart rate and blood pressure.":
    "中枢のα2Aアドレナリン受容体を活性化し、脳からの交感神経出力を減らして心拍数と血圧を低下させます。",
    # Benzonatate / ベンゾナテート
    "Numbs stretch receptors in the lungs and airways, reducing the cough reflex.":
    "肺と気道の伸展受容器を麻痺させ、咳反射を抑えます。",
    # Atropine / アトロピン
    "Reversible antagonist at muscarinic acetylcholine receptors, without distinguishing the M1, M2 and M3 subgroups.":
    "ムスカリン性アセチルコリン受容体の可逆的拮抗薬で、M1、M2、M3の各サブグループを区別しません。",
    # Vortioxetine / ボルチオキセチン
    "Multimodal Serotonergic Antidepressant":
    "多標的作用型セロトニン作動性抗うつ薬",
    # Vortioxetine / ボルチオキセチン
    "Combines SERT inhibition with direct modulation of multiple serotonin receptors: agonist at 5-HT1A, partial agonist at 5-HT1B, antagonist at 5-HT1D, 5-HT3, and 5-HT7 receptors. This multimodal mechanism enhances downstream release of serotonin, norepinephrine, dopamine, histamine, and acetylcholine. The 5-HT3 and 5-HT7 antagonism may contribute to procognitive effects.":
    "SERT阻害と、複数のセロトニン受容体への直接的な調節作用を併せ持ちます。5-HT1A受容体の作動薬、5-HT1B受容体の部分作動薬、5-HT1D、5-HT3、5-HT7受容体の拮抗薬です。この多面的な機序により、下流でのセロトニン、ノルアドレナリン、ドパミン、ヒスタミン、アセチルコリンの放出が高まります。5-HT3および5-HT7受容体への拮抗作用は、認知機能の改善作用に寄与する可能性があります。",
    # CoQ10 / ユビキノン
    "Mitochondrial Electron Carrier and Membrane Antioxidant (Endogenous Role)":
    "ミトコンドリアの電子伝達体・膜の抗酸化物質（内因性の役割）",
    # CoQ10 / ユビキノン
    "The body makes coenzyme Q10 itself. In mitochondria it carries electrons from complexes I and II to complex III; reduced, as ubiquinol, it is an antioxidant in cell membranes, directly and by regenerating vitamin E. By mouth it raises blood levels: in volunteers it enriched ubiquinol about fourfold in plasma and LDL, which then resisted oxidation longer in vitro. Uptake elsewhere is less settled: it raised plasma but not muscle levels in young men; in cardiac surgery it raised heart levels and mitochondrial efficiency, but hemodynamics and troponin release did not differ; in rats only liver and plasma rose. No cited work shows a supplement changing energy production in a healthy person.":
    "コエンザイムQ10は体内で合成されます。ミトコンドリアでは、複合体Iおよび複合体IIから複合体IIIへ電子を運びます。還元型のユビキノールになると細胞膜の抗酸化物質として、直接的に、またビタミンEを再生することによって働きます。経口で摂取すると血中濃度が上昇します。ボランティアでは血漿とLDL中のユビキノールが約4倍に増え、そのLDLはin vitroで酸化に対してより長く抵抗しました。他の組織への取り込みは、それほど明確ではありません。若い男性では血漿中の濃度は上昇したものの、筋肉中の濃度は上昇しませんでした。心臓手術では心臓中の濃度とミトコンドリアの効率が上昇しましたが、血行動態とトロポニンの放出に差はありませんでした。ラットで上昇したのは肝臓と血漿だけでした。引用した研究の中に、サプリメントが健康な人のエネルギー産生を変えることを示したものはありません。",
    # Doxylamine / ドキシラミン
    "Doxylamine acts primarily as an inverse agonist at H1 histamine receptors, an action responsible for its antihistaminic and sedative properties. To a lesser extent, doxylamine also acts as an antagonist at muscarinic acetylcholine receptors, an action that underlies its deliriant effects.\n\nDoxylamine is broken down in the liver by the cytochrome P450 enzymes CYP2D6, CYP1A2, and CYP2C9. Its primary metabolites are N-desmethyldoxylamine, N,N-didesmethyldoxylamine, and doxylamine N-oxide. Doxylamine reaches peak plasma concentration 1.5–2.5 hours after administration and has a half-life of 10–12 hours.\n\nAt sufficiently high doses, doxylamine may cause a false positive result on methadone screening tests.\n\nThe oral bioavailability of doxylamine is 24.7% and the intranasal bioavailability is 70.8%.":
    "ドキシラミンは、主にヒスタミンH1受容体の逆作動薬として作用し、この作用が抗ヒスタミン作用と鎮静作用をもたらします。それより弱い程度ですが、ムスカリン性アセチルコリン受容体の拮抗薬としても作用し、これがせん妄作用の基盤となります。\n\nドキシラミンは、肝臓でシトクロムP450酵素のCYP2D6、CYP1A2、CYP2C9によって分解されます。主な代謝物は、N-デスメチルドキシラミン、N,N-ジデスメチルドキシラミン、ドキシラミンN-オキシドです。ドキシラミンは使用から1.5〜2.5時間後に最高血漿中濃度に達し、半減期は10〜12時間です。\n\n十分に高い用量では、ドキシラミンがメサドンのスクリーニング検査で偽陽性を引き起こすことがあります。\n\nドキシラミンの経口バイオアベイラビリティは24.7%、経鼻バイオアベイラビリティは70.8%です。",
    # Colchicine / コルヒチン
    "Inhibits beta-tubulin polymerization into microtubules, reducing neutrophil activation and migration.":
    "βチューブリンの微小管への重合を阻害し、好中球の活性化と遊走を抑えます。",
    # 5-MeO-DMT / 5-メトキシ-N,N-ジメチルトリプタミン
    "Potent 5-HT1A and 5-HT2A Receptor Agonist":
    "強力な5-HT1A・5-HT2A受容体作動薬",
    # 5-MeO-DMT / 5-メトキシ-N,N-ジメチルトリプタミン
    "A potent agonist at serotonin 5-HT1A receptors with weaker activity at 5-HT2A (roughly 300-fold 5-HT1A selectivity). The dominant 5-HT1A activation distinguishes it from most classical psychedelics and contributes to its characteristic intense, ego-dissolving effects with relatively less visual distortion. Rapidly metabolized by MAO. The 5-HT1A component may produce cardiovascular effects including hypotension.":
    "セロトニン5-HT1A受容体の強力な作動薬で、5-HT2A受容体への作用はより弱いです（5-HT1Aへの選択性は約300倍）。5-HT1A受容体の活性化が優位である点が多くの古典的サイケデリックとの違いであり、視覚の歪みが比較的少なく、自我が溶けるような強烈な特有の作用に寄与します。MAOによって速やかに代謝されます。5-HT1A受容体への作用は、低血圧などの心血管系への影響をもたらす可能性があります。",
    # Oseltamivir / オセルタミビル、Zanamivir / ザナミビル
    "Inhibits influenza neuraminidase, blocking release of new viral particles from infected cells.":
    "インフルエンザウイルスのノイラミニダーゼを阻害し、感染細胞から新しいウイルス粒子が放出されるのを妨げます。",
    # Oseltamivir / オセルタミビル
    "Oseltamivir is an antiviral drug with activity against influenza virus.":
    "オセルタミビルは、インフルエンザウイルスに活性を示す抗ウイルス薬です。",
    # Phentermine / フェンテルミン
    "Sympathomimetic amine with pharmacologic activity similar to amphetamine.":
    "アンフェタミンに似た薬理活性を持つ交感神経刺激性アミンです。",
    # Loperamide / ロペラミド
    "Peripheral μ-Opioid Receptor Agonist":
    "末梢性μオピオイド受容体作動薬",
    # Loperamide / ロペラミド
    "Acts as a μ-opioid receptor agonist on myenteric plexus neurons in the gastrointestinal tract, reducing peristalsis and intestinal secretion. Does not cross the blood-brain barrier at therapeutic doses due to P-glycoprotein efflux, so it produces antidiarrheal effects without central opioid effects. At very high (supratherapeutic) doses, the efflux mechanism can be overwhelmed, producing central opioid effects and cardiotoxicity.":
    "消化管の筋層間神経叢のニューロンでμオピオイド受容体作動薬として作用し、蠕動運動と腸液の分泌を減らします。治療用量ではP糖タンパク質による排出のため血液脳関門を通過せず、中枢性のオピオイド作用を伴わずに止瀉作用を示します。非常に高い用量（治療用量を超える用量）では排出機構の能力を超えることがあり、中枢性のオピオイド作用と心毒性が生じます。",
    # Loperamide / ロペラミド
    "Loperamide is an opioid receptor agonist that acts on μ-opioid receptors in the myenteric plexus of the large intestine. Loperamide works similarly to morphine, reducing the activity of the myenteric plexus and thereby reducing the tone of the longitudinal and circular smooth muscle of the intestinal wall. It is considered to have low abuse potential due to its significant first-pass metabolism and P-glycoprotein-mediated efflux at the level of the blood-brain barrier. At ordinary oral exposures, low bioavailability and minimal CNS penetration keep central nervous system opioid effects from appearing; they do occur at far higher oral exposures.\n\nCo-administration of P-glycoprotein inhibitors such as quinidine may allow loperamide to cross the blood-brain barrier and produce central morphine-like effects. Studies have found that loperamide combined with quinidine produces respiratory depression, indicating its central opioid action.\n\nLoperamide is metabolized through the cytochrome P450 (CYP) system and is a substrate of the CYP3A4 isoenzyme. Co-administration of CYP3A4 inhibitors may increase loperamide concentrations.":
    "ロペラミドは、大腸の筋層間神経叢にあるμオピオイド受容体に作用するオピオイド受容体作動薬です。モルヒネと同様に働き、筋層間神経叢の活動を抑えることで、腸壁の縦走平滑筋と輪状平滑筋の緊張を低下させます。初回通過代謝が大きく、血液脳関門でP糖タンパク質によって排出されるため、乱用の可能性は低いとされています。通常の経口曝露量では、バイオアベイラビリティが低く中枢神経系への移行もごくわずかであるため、中枢神経系でのオピオイド作用は現れませんが、それをはるかに上回る経口曝露量では生じます。\n\nキニジンなどのP糖タンパク質阻害薬を併用すると、ロペラミドが血液脳関門を通過し、中枢性のモルヒネ様作用をもたらす可能性があります。研究では、ロペラミドとキニジンの併用が呼吸抑制を引き起こすことが確認されており、中枢性のオピオイド作用を示しています。\n\nロペラミドはシトクロムP450（CYP）系によって代謝され、CYP3A4アイソザイムの基質です。CYP3A4阻害薬を併用すると、ロペラミドの濃度が上昇する可能性があります。",
    # Topiramate / トピラマート
    "Multimodal Anticonvulsant":
    "多標的作用型抗けいれん薬",
    # Topiramate / トピラマート
    "Acts through several mechanisms: blocks voltage-gated sodium channels; potentiates GABA-A receptor activity at a benzodiazepine-independent site; antagonizes AMPA/kainate glutamate receptors; and inhibits carbonic anhydrase (isoenzymes II and IV). Combined GABAergic enhancement and glutamatergic reduction give broad-spectrum anticonvulsant activity, while carbonic-anhydrase inhibition underlies appetite suppression, paresthesia, and a tendency to metabolic acidosis.":
    "いくつかの機序によって作用します。電位依存性ナトリウムチャネルを遮断し、ベンゾジアゼピンとは無関係の部位でGABA-A受容体の活性を増強し、AMPA／カイニン酸型グルタミン酸受容体に拮抗し、炭酸脱水酵素（アイソザイムIIおよびIV）を阻害します。GABA作動性の増強とグルタミン酸作動性の低下が組み合わさることで、幅広い抗けいれん作用が得られます。一方、炭酸脱水酵素の阻害は、食欲抑制、感覚異常、代謝性アシドーシスの起こりやすさの基盤となります。",
    # Clozapine / クロザピン
    "Multi-Receptor Antagonist (Atypical Antipsychotic)":
    "多受容体拮抗薬（非定型抗精神病薬）",
    # Clozapine / クロザピン
    "Distinguished by high 5-HT2A affinity relative to D2, with uniquely rapid D2 dissociation ('fast-off' theory). Has significant affinity for D1, D3, D4, muscarinic M1/M4, histamine H1, and α1/α2-adrenergic receptors. This broad receptor profile underlies its efficacy in treatment-resistant schizophrenia. Risk of agranulocytosis necessitates blood monitoring.":
    "D2受容体と比べて5-HT2A受容体への親和性が高く、D2受容体からの解離が際立って速いこと（「fast-off」理論）が特徴です。D1、D3、D4、ムスカリンM1／M4、ヒスタミンH1、α1／α2アドレナリン受容体にも顕著な親和性を持ちます。この幅広い受容体特性が、治療抵抗性統合失調症に対する有効性の基盤となっています。無顆粒球症のリスクがあるため、血液モニタリングが必要です。",
    # Clozapine / クロザピン
    "Clozapine is classified as, and was the first, atypical antipsychotic. It binds to a wide range of central nervous system receptors and exhibits a distinctive pharmacological profile. It is a serotonin antagonist with strong binding affinity for the 5-HT and 5-HT receptor subtypes. Clozapine has clinically significant anticholinergic activity, which may make it one of the very few — possibly the only — antipsychotic that carries an extremely low probability of inducing tardive dyskinesia.\n\nIt also shows strong antagonist affinity at several dopaminergic receptors, but only weak antagonism at the dopamine D2 receptor, which is generally considered to be associated with neuroleptic activity.\n\nAgranulocytosis (severely reduced white blood cell count) is a major adverse reaction associated with the administration of this drug.":
    "クロザピンは非定型抗精神病薬に分類され、その最初の薬剤でもあります。中枢神経系の幅広い受容体に結合し、独特の薬理学的特性を示します。セロトニン拮抗薬であり、5-HTおよび5-HT受容体サブタイプに強い結合親和性を持ちます。クロザピンには臨床的に意義のある抗コリン作用があり、そのため、遅発性ジスキネジアを引き起こす確率が極めて低い、ごく少数の（もしかすると唯一の）抗精神病薬である可能性があります。\n\nいくつかのドパミン受容体にも強い拮抗親和性を示しますが、一般に神経遮断作用に関連すると考えられているドパミンD2受容体への拮抗作用は弱いものにとどまります。\n\n無顆粒球症（白血球数の著しい減少）は、この薬の使用に伴う重大な副作用です。",
    # Hydromorphone / ヒドロモルフォン
    "The hydromorphone molecule exerts its effects by binding to and activating μ-opioid receptors as a receptor agonist. This occurs because opioids are structurally similar to endogenous endorphins. Endorphins are associated with analgesia, sedation, cognitive euphoria, and physical euphoria. They can be released in response to pain, intense exercise, orgasm, or excitement. This mimicry of natural endorphins produces the euphoric, analgesic, and anxiolytic effects characteristic of the drug.\n\nThe recreational effects of this compound, including cognitive euphoria and physical euphoria, arise because opioids structurally mimic the endogenous endorphins that are naturally produced in the body and that similarly act on μ-opioid receptor clusters in the brain. Synthetic opioids such as heroin mimic these natural endorphins in a structural manner, thereby producing euphoric, analgesic, and anxiolytic effects. This is because natural endorphins are responsible for reducing pain, inducing sedation, and producing a sense of pleasure. Natural endorphins can be released in response to pain, intense exercise, orgasm, or general excitement.":
    "ヒドロモルフォン分子は、受容体作動薬としてμオピオイド受容体に結合し、活性化することで作用を発揮します。これは、オピオイドが内因性エンドルフィンと構造的に似ているためです。エンドルフィンは、鎮痛、鎮静、認知的多幸感、身体的多幸感に関連しています。痛み、激しい運動、オーガズム、興奮に反応して放出されることがあります。この天然のエンドルフィンの模倣が、この薬に特徴的な多幸作用、鎮痛作用、抗不安作用をもたらします。\n\n認知的多幸感や身体的多幸感を含む、この化合物の娯楽目的で求められる作用は、オピオイドが内因性エンドルフィンを構造的に模倣することで生じます。内因性エンドルフィンは体内で自然に産生され、同じように脳内のμオピオイド受容体群に作用します。ヘロインなどの合成オピオイドは、こうした天然のエンドルフィンを構造的に模倣し、それによって多幸作用、鎮痛作用、抗不安作用をもたらします。これは、天然のエンドルフィンが痛みを和らげ、鎮静を促し、快感を生み出す役割を担っているためです。天然のエンドルフィンは、痛み、激しい運動、オーガズム、または全般的な興奮に反応して放出されることがあります。",
    # Estradiol / エストラジオール
    "Estrogen Receptor Agonist (ERα / ERβ)":
    "エストロゲン受容体作動薬（ERα／ERβ）",
    # Estradiol / エストラジオール
    "The principal endogenous estrogen. It activates both estrogen receptor subtypes with similar preference; the subtypes sit in different tissues, which could contribute to tissue-selective action (Kuiper 1997). An injected ester is a prodrug released from its oil depot: enzymatic hydrolysis splits the valerate into 17β-estradiol and its fatty acid, handled thereafter as estradiol is after injection (Düsterberg 1985). The depot sets the time course: the cypionate peaks later and lasts longer than the valerate (Oriowo 1980); subcutaneous and intramuscular cypionate give similar exposure (Sierra-Ramírez 2011). Swallowed valerate is mostly lost to first-pass metabolism (Düsterberg 1985).":
    "主要な内因性エストロゲンです。2種類のエストロゲン受容体サブタイプの両方を同程度の選択性で活性化します。サブタイプは異なる組織に分布しており、これが組織選択的な作用に寄与している可能性があります（Kuiper 1997）。注射されたエステルは、油性デポから放出されるプロドラッグです。吉草酸エステルは酵素による加水分解で17β-エストラジオールと脂肪酸に分かれ、その後はエストラジオールを注射した場合と同じように処理されます（Düsterberg 1985）。時間経過を決めるのはデポです。シピオン酸エステルは吉草酸エステルよりもピークが遅く、長く持続します（Oriowo 1980）。シピオン酸エステルの皮下注射と筋肉内注射では、曝露量は同程度です（Sierra-Ramírez 2011）。経口で服用した吉草酸エステルは、大部分が初回通過代謝によって失われます（Düsterberg 1985）。",
    # Naratriptan / ナラトリプタン、Sumatriptan / スマトリプタン、Frovatriptan / フロバトリプタン、Almotriptan / アルモトリプタン
    "Activates 5-HT1B and 5-HT1D receptors, narrowing cranial blood vessels and reducing pain signaling.":
    "5-HT1B受容体および5-HT1D受容体を活性化し、頭蓋血管を収縮させて痛みの伝達を抑えます。",
    # GHB / 4-ヒドロキシ酪酸ナトリウム
    "GHB Receptor and GABA-B Receptor Agonist":
    "GHB受容体・GABA-B受容体作動薬",
    # GHB / 4-ヒドロキシ酪酸ナトリウム
    "Acts as an agonist at the GHB receptor (a distinct Gi/Go-coupled GPCR, GPR172A) and at GABA-B receptors. At lower concentrations, GHB-receptor activation modulates dopamine and glutamate release, producing a stimulatory/euphoric phase; at higher concentrations GABA-B agonism predominates, producing sedation, deep sleep, and anesthesia. An endogenous brain substance synthesized from GABA. The steep dose-response curve makes the margin between recreational and overdose doses dangerously narrow.":
    "GHB受容体（Gi／Go共役型の独立したGPCRであるGPR172A）およびGABA-B受容体の作動薬として作用します。低濃度では、GHB受容体の活性化がドパミンとグルタミン酸の放出を調節し、刺激と多幸感の段階をもたらします。高濃度ではGABA-B受容体への作動作用が優位となり、鎮静、深い眠り、麻酔をもたらします。GABAから合成される内因性の脳内物質です。用量反応曲線が急峻なため、娯楽目的の用量と過剰摂取となる用量の差は危険なほど小さくなっています。",
    # Progesterone / プロゲステロン
    "Steroid that transforms a proliferative endometrium into a secretory endometrium in the presence of estrogen.":
    "エストロゲンの存在下で、増殖期の子宮内膜を分泌期の子宮内膜へ変化させるステロイドです。",
    # Montelukast / モンテルカスト
    "Leukotriene Receptor Antagonist":
    "ロイコトリエン受容体拮抗薬",
    # Montelukast / モンテルカスト
    "Selectively antagonizes the cysteinyl leukotriene receptor CysLT1, blocking the bronchoconstrictive and pro-inflammatory effects of the cysteinyl leukotrienes C4, D4, and E4, potent inflammatory mediators released by mast cells, eosinophils, and other immune cells. Reduces bronchospasm, mucus secretion, and eosinophilic airway inflammation in asthma.":
    "システイニルロイコトリエン受容体CysLT1に選択的に拮抗し、システイニルロイコトリエンC4、D4、E4による気管支収縮作用と炎症促進作用を遮断します。これらは、肥満細胞、好酸球、その他の免疫細胞から放出される強力な炎症メディエーターです。喘息における気管支痙攣、粘液分泌、好酸球性気道炎症を軽減します。",
    # RK-0202
    "Acetylcysteine maintains or restores hepatic glutathione and acts as an alternate conjugation substrate for acetaminophen's reactive metabolite.":
    "アセチルシステインは、肝臓のグルタチオンを維持または回復させ、アセトアミノフェンの反応性代謝物に対する代替の抱合基質として働きます。",
    # Carisoprodol / カリソプロドール
    "GABA-A Modulator (via Meprobamate Metabolite)":
    "GABA-A受容体調節薬（代謝物メプロバメートを介する）",
    # Carisoprodol / カリソプロドール
    "A carbamate muscle relaxant that is partly metabolized to meprobamate, itself a positive allosteric modulator at GABA-A receptors with barbiturate-like activity. The parent compound also acts directly at GABA-A receptors, allosterically potentiating and, at higher concentrations, directly gating the channel in a barbiturate-like manner (blocked by bemegride but not flumazenil) via a site distinct from the benzodiazepine, barbiturate, and neurosteroid sites; this direct action is partly independent of meprobamate. Produces muscle relaxation, sedation, and anxiolysis. The meprobamate metabolite has a long half-life and contributes to dependence potential.":
    "カルバメート系の筋弛緩薬で、一部がメプロバメートに代謝されます。メプロバメート自体も、バルビツール酸系様の活性を持つGABA-A受容体の陽性アロステリック調節薬です。親化合物もGABA-A受容体に直接作用し、アロステリックに増強するほか、高濃度ではバルビツール酸系と同じような形でチャネルを直接開きます（ベメグリドでは遮断されますが、フルマゼニルでは遮断されません）。この作用は、ベンゾジアゼピン、バルビツール酸系、神経ステロイドの各部位とは異なる部位を介しており、一部はメプロバメートとは独立しています。筋弛緩、鎮静、抗不安作用をもたらします。代謝物のメプロバメートは半減期が長く、依存を引き起こす可能性に寄与します。",
    # Carisoprodol / カリソプロドール
    "The mechanism of action of Carisoprodol in relieving discomfort associated with acute painful musculoskeletal conditions has not been clearly identified. In animal studies, muscle relaxation induced by Carisoprodol is associated with altered interneuronal activity in the spinal cord and in the descending reticular formation of the brain.":
    "急性の痛みを伴う筋骨格系疾患に関連する不快感をカリソプロドールが和らげる作用機序は、明確には特定されていません。動物試験では、カリソプロドールによる筋弛緩は、脊髄および脳の下行性網様体における介在ニューロン活動の変化と関連しています。",
    # Carisoprodol / カリソプロドール
    "Carisoprodol is a prodrug: besides having some effects of its own, it is metabolized to meprobamate. The precise mechanism of action of meprobamate is not fully understood. It is generally thought to act like benzodiazepines and barbiturates, as a positive allosteric modulator of the GABA receptor. Unlike barbiturates and benzodiazepines, meprobamate has been shown in animal studies to retain most of its effects even in the absence of gamma-aminobutyric acid. Other sources state that meprobamate is also an adenosine reuptake inhibitor, which makes it unusual among hypnotics.\n\nCarisoprodol is metabolized in the liver by the cytochrome P450 2C19 enzyme and has a biological half-life of about two hours. Carisoprodol and its metabolites are excreted by the kidneys in urine.":
    "カリソプロドールはプロドラッグです。それ自体もいくらか作用を持ちますが、代謝されてメプロバメートになります。メプロバメートの正確な作用機序は、完全には解明されていません。一般的には、ベンゾジアゼピンやバルビツール酸系と同様に、GABA受容体の陽性アロステリック調節薬として作用すると考えられています。バルビツール酸系やベンゾジアゼピンとは異なり、メプロバメートはγ-アミノ酪酸が存在しない場合でも作用の大部分を保つことが、動物試験で示されています。メプロバメートはアデノシン再取り込み阻害薬でもあるとする情報源もあり、これは催眠薬の中では珍しい特徴です。\n\nカリソプロドールは肝臓でシトクロムP450 2C19酵素によって代謝され、生物学的半減期は約2時間です。カリソプロドールとその代謝物は、腎臓から尿中に排泄されます。",
    # Amiodarone / アミオダロン
    "Blocks potassium, calcium, and sodium channels in heart tissue, prolonging the cardiac action potential; also blocks alpha and beta-adrenergic receptors.":
    "心臓組織のカリウム、カルシウム、ナトリウムチャネルを遮断し、心筋の活動電位を延長させます。αおよびβアドレナリン受容体も遮断します。",
    # Fluconazole / フルコナゾール
    "Inhibits fungal cytochrome P450 14-alpha-demethylase, blocking ergosterol synthesis in the cell membrane.":
    "真菌のシトクロムP450 14α-脱メチル化酵素を阻害し、細胞膜でのエルゴステロール合成を遮断します。",
    # Fluconazole / フルコナゾール
    "Fluconazole is a highly selective inhibitor of fungal cytochrome P-450 dependent enzyme lanosterol 14-α-demethylase. This enzyme functions to convert lanosterol to ergosterol. The subsequent loss of normal sterols correlates with the accumulation of 14-α-methyl sterols in fungi and may be responsible for the fungistatic activity of Fluconazole. Mammalian cell demethylation is much less sensitive to Fluconazole inhibition.":
    "フルコナゾールは、真菌のシトクロムP-450依存性酵素であるラノステロール14-α-脱メチル化酵素の、選択性の高い阻害薬です。この酵素は、ラノステロールをエルゴステロールに変換する働きを持ちます。その結果起こる正常なステロールの減少は、真菌内での14-α-メチルステロールの蓄積と相関しており、これがフルコナゾールの静真菌作用の要因である可能性があります。哺乳類細胞の脱メチル化は、フルコナゾールによる阻害をはるかに受けにくいです。",
    # Pethidine / ペチジン
    "Opioids produce their effects by binding to and activating μ-opioid receptors. This occurs because opioids structurally mimic endogenous endorphins that are naturally present in the body and that likewise act on the μ-opioid receptor system. This structural mimicry accounts for the physical euphoria, analgesia, and anxiolytic effects of opioids. This is because endorphins are responsible for reducing pain, inducing drowsiness, and producing pleasure. They can be released during pain, vigorous exercise, orgasm, or general excitement. The oral bioavailability of pethidine can range from 50% to approximately 60%.\n\nCompared to traditional opioids, pethidine has a highly distinctive pharmacological profile. In addition to being an opioid, pethidine is a muscarinic acetylcholine receptor antagonist. Pethidine is also a dopamine reuptake inhibitor and a norepinephrine reuptake inhibitor. Pethidine is a κ-opioid receptor agonist, and its metabolite norpethidine is a potent serotonin reuptake inhibitor.":
    "オピオイドは、μオピオイド受容体に結合して活性化することで作用をもたらします。これは、体内に自然に存在し、同じくμオピオイド受容体系に作用する内因性エンドルフィンを、オピオイドが構造的に模倣するためです。この構造的な模倣が、オピオイドの身体的多幸感、鎮痛作用、抗不安作用の要因です。エンドルフィンは痛みを和らげ、眠気を誘い、快感を生み出す役割を担っているためです。痛み、激しい運動、オーガズム、または全般的な興奮の際に放出されることがあります。ペチジンの経口バイオアベイラビリティは、50%から約60%の範囲です。\n\n従来のオピオイドと比べて、ペチジンは非常に独特な薬理学的特性を持ちます。オピオイドであることに加え、ムスカリン性アセチルコリン受容体拮抗薬でもあります。ドパミン再取り込み阻害薬およびノルアドレナリン再取り込み阻害薬でもあります。さらに、κオピオイド受容体作動薬であり、代謝物のノルペチジンは強力なセロトニン再取り込み阻害薬です。",
    # Carbamazepine / カルバマゼピン、Oxcarbazepine / オクスカルバゼピン
    "Voltage-Gated Sodium Channel Blocker":
    "電位依存性ナトリウムチャネル遮断薬",
    # Carbamazepine / カルバマゼピン
    "Primarily blocks voltage-gated sodium channels by binding their inactivated state, reducing sustained repetitive firing and limiting seizure spread; reduced glutamate release follows secondarily from this sodium-channel blockade. Has additional minor effects on adenosine receptors and voltage-gated calcium channels. The active metabolite carbamazepine-10,11-epoxide contributes to both therapeutic and adverse effects.":
    "主に、不活性化状態の電位依存性ナトリウムチャネルに結合してこれを遮断し、持続的な反復発火を減らして発作の広がりを抑えます。グルタミン酸放出の減少は、このナトリウムチャネル遮断に伴って二次的に生じます。アデノシン受容体および電位依存性カルシウムチャネルにも軽微な作用があります。活性代謝物のカルバマゼピン-10,11-エポキシドは、治療効果と副作用の両方に寄与します。",
    # Salbutamol / サルブタモール
    "β2-Adrenergic Receptor Agonist (Short-Acting Bronchodilator)":
    "β2アドレナリン受容体作動薬（短時間作用型気管支拡張薬）",
    # Salbutamol / サルブタモール
    "Selectively activates β2-adrenergic receptors on airway smooth muscle, coupling through Gs to stimulate adenylyl cyclase and raise intracellular cAMP. The resulting protein kinase A activation relaxes bronchial smooth muscle, providing rapid bronchodilation. Raised cAMP also inhibits mast cell degranulation and stimulates mucociliary clearance.":
    "気道平滑筋のβ2アドレナリン受容体を選択的に活性化し、Gsを介してアデニル酸シクラーゼを刺激して細胞内cAMPを増加させます。その結果起こるプロテインキナーゼAの活性化が気管支平滑筋を弛緩させ、速やかに気管支を拡張します。cAMPの増加は、肥満細胞の脱顆粒も阻害し、粘液線毛クリアランスを促進します。",
    # Salbutamol / サルブタモール
    "In vitro studies and in vivo pharmacologic studies have demonstrated that albuterol has a preferential effect on beta 2 -adrenergic receptors compared with isoproterenol. While it is recognized that beta 2 -adrenergic receptors are the predominant receptors in bronchial smooth muscle, data indicate that there is a population of beta 2 -receptors in the human heart existing in a concentration between 10% and 50% of cardiac beta-adrenergic receptors. The precise function of these receptors has not been established. Activation of beta 2 -adrenergic receptors on airway smooth muscle leads to the activation of adenylcyclase and to an increase in the intracellular concentration of cyclic-3′,5′-adenosine monophosphate (cyclic AMP). This increase of cyclic AMP leads to the activation of protein kinase A, which inhibits the phosphorylation of myosin and lowers intracellular ionic calcium concentrations, resulting in relaxation.":
    "in vitro試験およびin vivo薬理試験により、サルブタモールはイソプロテレノールと比べてβ2アドレナリン受容体に優先的に作用することが示されています。β2アドレナリン受容体は気管支平滑筋の主要な受容体と認識されていますが、ヒトの心臓にもβ2受容体の集団が存在し、その濃度は心臓のβアドレナリン受容体の10%から50%であることを示すデータがあります。これらの受容体の正確な機能は確立されていません。気道平滑筋のβ2アドレナリン受容体が活性化されると、アデニル酸シクラーゼが活性化し、サイクリック-3′,5′-アデノシン一リン酸（サイクリックAMP）の細胞内濃度が上昇します。このサイクリックAMPの増加はプロテインキナーゼAの活性化につながり、ミオシンのリン酸化を阻害して細胞内のカルシウムイオン濃度を低下させ、その結果、弛緩が起こります。",
    # Allopurinol / アロプリノール、Febuxostat / フェブキソスタット
    "Inhibits xanthine oxidase, reducing uric acid production.":
    "キサンチンオキシダーゼを阻害し、尿酸の産生を減少させます。",
    # Bismuth subsalicylate / 次サリチル酸ビスマス
    "Coats the stomach lining and has mild antacid, anti-inflammatory, and antimicrobial actions.":
    "胃の粘膜を覆い、軽度の制酸作用、抗炎症作用、抗菌作用を示します。",
    # Heparin
    "Binds antithrombin III to enhance its serine protease activity, inactivating coagulation factors Xa and IIa.":
    "アンチトロンビンIIIに結合してそのセリンプロテアーゼ活性を高め、血液凝固因子XaおよびIIaを不活化します。",
    # L-Theanine / テアニン
    "Glutamate Analogue with GABAergic and Serotonergic Effects":
    "GABA作動性・セロトニン作動性作用を持つグルタミン酸類似体",
    # L-Theanine / テアニン
    "An amino-acid analogue of glutamate found in tea leaves that crosses the blood-brain barrier. Its receptor pharmacology is poorly characterized: the best-supported direct interaction is low-affinity (micromolar) binding at ionotropic glutamate receptors (NMDA, AMPA, kainate) by structural mimicry of glutamate, which may produce weak antagonism. Animal studies report downstream increases in brain GABA, serotonin, and dopamine and modulation of EEG alpha-wave activity, though these are not established direct receptor actions. Promotes relaxation without sedation and may attenuate the anxiogenic effects of caffeine when co-administered.":
    "茶葉に含まれる、グルタミン酸のアミノ酸類似体で、血液脳関門を通過します。受容体薬理は十分に明らかにされていません。最も裏付けのある直接的な相互作用は、グルタミン酸の構造的模倣によるイオンチャネル型グルタミン酸受容体（NMDA、AMPA、カイニン酸）への低親和性（マイクロモル濃度域）の結合で、弱い拮抗作用をもたらす可能性があります。動物試験では、脳内のGABA、セロトニン、ドパミンの下流での増加や、脳波のα波活動の調節が報告されていますが、これらは受容体への直接作用として確立されたものではありません。鎮静を伴わずにリラックスを促し、カフェインと併用した場合にはその不安惹起作用を弱める可能性があります。",
    # Digoxin / ジゴキシン
    "Inhibits the sodium-potassium ATPase pump in heart cells, increasing intracellular calcium and boosting cardiac contraction; also slows conduction through the AV node.":
    "心筋細胞のナトリウム・カリウムATPアーゼポンプを阻害し、細胞内カルシウムを増やして心収縮を強めます。房室結節の伝導も遅らせます。",
    # Doxepin
    "Blocks the serotonin and norepinephrine transporters, and blocks histamine H1, alpha-1 adrenergic, and muscarinic receptors.":
    "セロトニントランスポーターおよびノルアドレナリントランスポーターを阻害し、ヒスタミンH1、α1アドレナリン、ムスカリン受容体を遮断します。",
    # Doxepin
    "Doxepin binds with high affinity to the histamine H 1 receptor (Ki < 1 nM) where it functions as an antagonist. The exact mechanism by which doxepin exerts its sleep maintenance effect is unknown but is believed due to its antagonism of the H 1 receptor.":
    "ドキセピンはヒスタミンH1受容体に高い親和性（Ki < 1 nM）で結合し、拮抗薬として機能します。ドキセピンが睡眠維持作用を発揮する正確な機序は不明ですが、H1受容体への拮抗作用によるものと考えられています。",
    # Memantine / メマンチン
    "Low-to-moderate affinity uncompetitive open-channel NMDA receptor antagonist.":
    "低〜中程度の親和性を持つ、不競合的な開口チャネル型NMDA受容体拮抗薬です。",
    # Tapentadol / タペンタドール
    "μ-Opioid Receptor Agonist and Norepinephrine Reuptake Inhibitor":
    "μオピオイド受容体作動薬・ノルアドレナリン再取り込み阻害薬",
    # Tapentadol / タペンタドール
    "Combines μ-opioid receptor (MOR) agonism with norepinephrine reuptake inhibition (NET blockade) in a single molecule. Unlike tramadol, does not require metabolic activation and does not significantly affect serotonin. The dual mechanism provides synergistic analgesia with a lower opioid burden and reduced gastrointestinal side effects relative to equianalgesic classical opioids.":
    "μオピオイド受容体（MOR）作動作用とノルアドレナリン再取り込み阻害（NET遮断）を、単一の分子で併せ持ちます。トラマドールとは異なり、代謝による活性化を必要とせず、セロトニンにも顕著な影響を与えません。この二重の機序は相乗的な鎮痛をもたらし、同等の鎮痛効果を示す用量の古典的オピオイドと比べて、オピオイドとしての負荷が低く、消化器系の副作用も少なくなります。",
    # Phenibut
    "GABA-B Receptor Agonist and α2δ Calcium Channel Ligand":
    "GABA-B受容体作動薬・α2δカルシウムチャネルリガンド",
    # Phenibut
    "A synthetic phenyl derivative of GABA that, unlike GABA, crosses the blood-brain barrier. Acts as a GABA-B receptor agonist (anxiolytic, sedative) and binds the α2δ subunit of voltage-gated calcium channels in a gabapentinoid manner, reducing excitatory neurotransmitter release; the R-enantiomer's α2δ affinity is comparable to or greater than its GABA-B affinity. At high doses may weakly potentiate GABA-A receptors.":
    "GABAの合成フェニル誘導体で、GABAとは異なり血液脳関門を通過します。GABA-B受容体作動薬として作用し（抗不安、鎮静）、ガバペンチノイドと同様に電位依存性カルシウムチャネルのα2δサブユニットに結合して、興奮性神経伝達物質の放出を減らします。R体のα2δへの親和性は、GABA-Bへの親和性と同等かそれ以上です。高用量では、GABA-A受容体を弱く増強する可能性があります。",
    # Phenibut
    "Phenibut has a more complex pharmacological profile than many other depressants. Unlike benzodiazepines, phenibut acts as a full agonist at GABAB receptors, similar to baclofen and high-dose GHB. At higher doses, phenibut loses its selectivity for GABAB and gains additional activity as a GABAA agonist. Phenibut's action at GABAB receptors is responsible for its sedative effects.\n\nPhenibut also binds to and blocks voltage-dependent calcium channels (VDCCs) containing alpha-2-delta subunits, analogously to gabapentinoid drugs such as gabapentin and pregabalin. Both enantiomers of phenibut exhibit this action with similar potency. The R-enantiomer displays fivefold greater affinity for alpha-2-delta-containing voltage-gated calcium channels relative to GABAB receptors, while the S-enantiomer has no activity at GABAB receptors.\n\nThe analgesic effects of phenibut in rodents are mediated not by GABAB receptors but by blockade of voltage-gated calcium channels containing alpha-2-delta subunits.":
    "フェニブットは、他の多くの中枢神経抑制薬よりも複雑な薬理学的特性を持ちます。ベンゾジアゼピンとは異なり、バクロフェンや高用量のGHBと同様に、GABAB受容体の完全作動薬として作用します。用量が高くなると、フェニブットはGABABへの選択性を失い、GABAA作動薬としての活性も加わります。フェニブットの鎮静作用は、GABAB受容体への作用によるものです。\n\nフェニブットはまた、ガバペンチンやプレガバリンなどのガバペンチノイド系薬剤と同様に、α2δサブユニットを含む電位依存性カルシウムチャネル（VDCC）に結合して遮断します。フェニブットの両鏡像異性体は、同程度の効力でこの作用を示します。R体は、GABAB受容体と比べて、α2δを含む電位依存性カルシウムチャネルに5倍高い親和性を示します。一方、S体はGABAB受容体に対する活性を持ちません。\n\nげっ歯類におけるフェニブットの鎮痛作用は、GABAB受容体ではなく、α2δサブユニットを含む電位依存性カルシウムチャネルの遮断を介しています。",
    # Triamcinolone / トリアムシノロン、Budesonide / ブデソニド、Betamethasone / ベタメタゾン、Mometasone ほか18件
    "Activates glucocorticoid receptors, reducing local inflammation and immune activity.":
    "糖質コルチコイド受容体を活性化し、局所の炎症と免疫活性を抑えます。",
    # Sumatriptan / スマトリプタン
    "Sumatriptan is an agonist for a vascular 5-hydroxytryptamine 1 receptor subtype (probably a member of the 5-HT 1D family) having only a weak affinity for 5-HT 1A, 5-HT 5A, and 5-HT 7 receptors and no significant affinity (as measured using standard radioligand binding assays) or pharmacological activity at 5-HT 2, 5-HT 3, or 5-HT 4 receptor subtypes or at alpha 1-, alpha 2-, or beta-adrenergic; dopamine 1; dopamine 2; muscarinic; or benzodiazepine receptors. The vascular 5-HT 1 receptor subtype that sumatriptan activates is present on cranial arteries in both dog and primate, on the human basilar artery, and in the vasculature of human dura mater and mediates vasoconstriction. This action in humans correlates with the relief of migraine headache. In addition to causing vasoconstriction, experimental data from animal studies show that sumatriptan also activates 5-HT 1 receptors on peripheral terminals of the trigeminal nerve innervating cranial blood vessels.":
    "スマトリプタンは、血管の5-ヒドロキシトリプタミン1受容体サブタイプ（おそらく5-HT1Dファミリーの一員）の作動薬です。5-HT1A、5-HT5A、5-HT7受容体への親和性は弱く、5-HT2、5-HT3、5-HT4受容体サブタイプ、およびα1、α2、βアドレナリン受容体、ドパミン1、ドパミン2、ムスカリン、ベンゾジアゼピン受容体には、顕著な親和性（標準的な放射性リガンド結合試験で測定）も薬理活性も示しません。スマトリプタンが活性化する血管の5-HT1受容体サブタイプは、イヌと霊長類の頭蓋動脈、ヒトの脳底動脈、ヒト硬膜の血管系に存在し、血管収縮を媒介します。ヒトにおけるこの作用は、片頭痛の軽減と相関します。血管収縮を引き起こすことに加え、動物試験の実験データからは、スマトリプタンが頭蓋血管を支配する三叉神経の末梢終末にある5-HT1受容体も活性化することが示されています。",
    # Mitragynine / ミトラギニン、Kratom
    "Partial μ-Opioid Agonist and Adrenergic/Serotonergic Modulator":
    "μオピオイド受容体部分作動薬・アドレナリン／セロトニン作動系調節薬",
    # Mitragynine / ミトラギニン
    "The primary alkaloid in kratom. Acts as a partial agonist at μ-opioid receptors (MOR), producing dose-dependent analgesic and euphoric effects. At lower doses, stimulant-like effects are attributed to α2-adrenergic agonism and 5-HT2A antagonism. The metabolite 7-hydroxymitragynine has substantially higher MOR potency. Also acts as a κ-opioid receptor antagonist.":
    "クラトムの主要アルカロイドです。μオピオイド受容体（MOR）の部分作動薬として作用し、用量に応じた鎮痛作用と多幸作用をもたらします。低用量でみられる中枢神経刺激薬様の作用は、α2アドレナリン受容体作動作用と5-HT2A受容体拮抗作用によるものとされています。代謝物の7-ヒドロキシミトラギニンは、MORに対する効力が大幅に高いです。κオピオイド受容体の拮抗薬としても作用します。",
    # Phenylephrine / フェニレフリン、Oxymetazoline / オキシメタゾリン
    "An alpha-adrenergic agonist that constricts blood vessels in the nasal lining, shrinking swollen nasal tissue.":
    "αアドレナリン受容体作動薬で、鼻粘膜の血管を収縮させ、腫れた鼻の組織を縮小させます。",
    # Acyclovir / アシクロビル
    "Blocks viral DNA polymerase and terminates the growing viral DNA chain after incorporation as a nucleoside analog.":
    "ウイルスのDNAポリメラーゼを阻害し、ヌクレオシド類似体として取り込まれた後、伸長中のウイルスDNA鎖を終結させます。",
    # Valacyclovir / バラシクロビル
    "Converts to acyclovir, which blocks viral DNA polymerase and terminates the growing viral DNA chain.":
    "アシクロビルに変換され、ウイルスのDNAポリメラーゼを阻害して、伸長中のウイルスDNA鎖を終結させます。",
    # Chlordiazepoxide / クロルジアゼポキシド
    "Binds the benzodiazepine site of GABA-A receptors, enhancing GABA's inhibitory effect on neurons.":
    "GABA-A受容体のベンゾジアゼピン結合部位に結合し、神経細胞に対するGABAの抑制作用を増強します。",
    # Chlordiazepoxide / クロルジアゼポキシド
    "Chlordiazepoxide is a prodrug of nordazepam. Nordazepam acts as a partial agonist at ω1 and ω2 benzodiazepine receptors, which are allosteric sites on GABA-A receptors. Conformational changes caused by van der Waals forces increase GABA-A receptor activation by about 300%. Nordazepam is a metabolite of many benzodiazepines and is slowly metabolized to oxazepam (which has full agonist activity), followed by conjugation.":
    "クロルジアゼポキシドはノルダゼパムのプロドラッグです。ノルダゼパムは、GABA-A受容体上のアロステリック部位であるω1およびω2ベンゾジアゼピン受容体の部分作動薬として作用します。ファンデルワールス力による立体構造の変化が、GABA-A受容体の活性化を約300%増加させます。ノルダゼパムは多くのベンゾジアゼピンの代謝物で、ゆっくりとオキサゼパム（完全作動薬としての活性を持つ）に代謝され、その後抱合を受けます。",
    # Levofloxacin / レボフロキサシン半水和物
    "Bacterial DNA Gyrase and Topoisomerase IV Inhibitor":
    "細菌DNAジャイレース・トポイソメラーゼIV阻害薬",
    # Levofloxacin / レボフロキサシン半水和物
    "Inhibits bacterial DNA gyrase (topoisomerase II) and topoisomerase IV, enzymes essential for DNA replication, transcription, repair, and recombination. DNA gyrase inhibition prevents supercoil relaxation; topoisomerase IV inhibition prevents daughter chromosome separation. These actions are bactericidal. Human topoisomerases are structurally different, providing selectivity.":
    "細菌のDNAジャイレース（トポイソメラーゼII）およびトポイソメラーゼIVを阻害します。これらはDNAの複製、転写、修復、組換えに不可欠な酵素です。DNAジャイレースの阻害は超らせんの弛緩を妨げ、トポイソメラーゼIVの阻害は娘染色体の分離を妨げます。これらの作用は殺菌的です。ヒトのトポイソメラーゼは構造が異なるため、選択性が得られます。",
    # Valproate / バルプロ酸
    "Multimodal Anticonvulsant and Mood Stabilizer":
    "多標的作用型抗けいれん薬・気分安定薬",
    # Valproate / バルプロ酸
    "Acts through several mechanisms: raises brain GABA by inhibiting GABA transaminase and enhancing GABA synthesis; blocks voltage-gated sodium channels to reduce repetitive neuronal firing; inhibits T-type calcium channels in thalamic neurons; and inhibits histone deacetylases (HDACs).":
    "いくつかの機序によって作用します。GABAトランスアミナーゼを阻害し、GABA合成を促進することで脳内のGABAを増加させます。また、電位依存性ナトリウムチャネルを遮断して神経細胞の反復発火を減らし、視床ニューロンのT型カルシウムチャネルを阻害し、ヒストン脱アセチル化酵素（HDAC）を阻害します。",
    # Carvedilol / カルベジロール
    "Non-Selective β-Blocker with α1 Antagonism and Antioxidant Properties":
    "α1受容体拮抗作用と抗酸化作用を持つ非選択的β遮断薬",
    # Carvedilol / カルベジロール
    "Blocks β1-, β2-, and α1-adrenergic receptors, combining cardiac output reduction with arterial vasodilation. The α1 blockade produces direct vasodilation, distinguishing it from pure β-blockers. Also exhibits antioxidant and anti-proliferative properties that may contribute additional cardiovascular protection beyond blood-pressure lowering.":
    "β1、β2、α1アドレナリン受容体を遮断し、心拍出量の低下と動脈の血管拡張を併せてもたらします。α1受容体の遮断は直接的な血管拡張をもたらし、これが純粋なβ遮断薬との違いです。抗酸化作用と抗増殖作用も示し、血圧低下にとどまらない心血管保護に寄与する可能性があります。",
    # Carvedilol / カルベジロール
    "Carvedilol is a racemic mixture in which nonselective β‑adrenoreceptor blocking activity is present in the S(-) enantiomer and α 1 ‑adrenergic blocking activity is present in both R(+) and S(-) enantiomers at equal potency. Carvedilol has no intrinsic sympathomimetic activity.":
    "カルベジロールはラセミ混合物で、非選択的βアドレナリン受容体遮断活性はS(-)体にあり、α1アドレナリン受容体遮断活性はR(+)体とS(-)体の両方に同等の効力で存在します。カルベジロールには内因性交感神経刺激作用がありません。",
    # Dicyclomine / ジサイクロミン
    "Blocks acetylcholine receptors and acts directly on smooth muscle, relieving gastrointestinal spasms.":
    "アセチルコリン受容体を遮断し、平滑筋にも直接作用して、消化管の痙攣を和らげます。",
    # Tamsulosin / タムスロシン、Silodosin / シロドシン
    "Selectively blocks alpha-1A adrenergic receptors in the prostate, relaxing smooth muscle around the bladder neck.":
    "前立腺のα1Aアドレナリン受容体を選択的に遮断し、膀胱頸部周囲の平滑筋を弛緩させます。",
    # Amantadine / アマンタジン
    "Amantadine is a weak NMDA receptor antagonist (Ki = 10 µM) that increases dopamine release and blocks dopamine reuptake. It also inhibits nicotinic acetylcholine receptors (nAChRs).\n\nAmantadine has been found to bind to and act as an agonist at the σ1 receptor (Ki = 7.44 µM), and activation of the σ1 receptor has been implicated in the dopaminergic effects.\n\nThe antiviral and psychoactive mechanisms of action of amantadine are unrelated. The mechanism underlying amantadine's antiviral activity involves interference with the viral protein M2, a proton channel.":
    "アマンタジンは弱いNMDA受容体拮抗薬（Ki = 10 µM）で、ドパミンの放出を増やし、ドパミンの再取り込みを阻害します。ニコチン性アセチルコリン受容体（nAChR）も阻害します。\n\nアマンタジンはσ1受容体に結合し、作動薬として作用することが確認されています（Ki = 7.44 µM）。σ1受容体の活性化は、ドパミン作動性の作用に関与することが示唆されています。\n\nアマンタジンの抗ウイルス作用と精神作用の機序は、互いに無関係です。抗ウイルス活性の基盤となる機序には、プロトンチャネルであるウイルスタンパク質M2への干渉が関与しています。",
    # Ipratropium、Glycopyrrolate、Tiotropium / チオトロピウム、Umeclidinium ほか1件
    "Blocks muscarinic receptors in the airways, relaxing airway smooth muscle.":
    "気道のムスカリン受容体を遮断し、気道平滑筋を弛緩させます。",
    # Vitamin D3 / コレカルシフェロール
    "Prohormone of Calcitriol, the Vitamin D Receptor Ligand (Essential Nutrient)":
    "ビタミンD受容体リガンドであるカルシトリオールのプロホルモン（必須栄養素）",
    # Vitamin D3 / コレカルシフェロール
    "Cholecalciferol is inactive itself and needs two hydroxylations. In the liver it becomes 25-hydroxyvitamin D (25(OH)D), mainly through CYP2R1, a step with little if any feedback regulation; CYP27B1, chiefly in the kidney, then makes 1,25-dihydroxyvitamin D (calcitriol). Calcitriol binds the vitamin D receptor, a nuclear receptor that usually pairs with RXR to regulate gene transcription. Parathyroid hormone stimulates CYP27B1, while FGF23 and calcitriol itself inhibit it, and calcitriol induces CYP24A1, which breaks down both 25(OH)D and calcitriol. The result is greater calcium absorption from the gut and the calcium and phosphate levels that bone mineralization needs.":
    "コレカルシフェロールはそれ自体では不活性で、2回の水酸化を必要とします。肝臓では主にCYP2R1によって25-ヒドロキシビタミンD（25(OH)D）になります。この段階はフィードバック調節をほとんど、あるいはまったく受けません。次に、主に腎臓でCYP27B1が1,25-ジヒドロキシビタミンD（カルシトリオール）を生成します。カルシトリオールは、通常RXRと対になって遺伝子転写を調節する核内受容体、ビタミンD受容体に結合します。副甲状腺ホルモンはCYP27B1を刺激する一方、FGF23とカルシトリオール自体はこれを阻害します。カルシトリオールはCYP24A1を誘導し、この酵素は25(OH)Dとカルシトリオールの両方を分解します。その結果、腸からのカルシウム吸収が高まり、骨の石灰化に必要なカルシウムとリン酸の濃度が得られます。",
    # Zidovudine / ジドブジン
    "Zidovudine is an antiRetroviral agent.":
    "ジドブジンは抗レトロウイルス薬です。",
    # Valsartan / バルサルタン、Olmesartan / オルメサルタン
    "Angiotensin II Receptor Blocker (ARB)":
    "アンジオテンシンII受容体拮抗薬（ARB）",
    # Valsartan / バルサルタン、Olmesartan / オルメサルタン
    "Selectively blocks angiotensin II type 1 (AT1) receptors, preventing the vasoconstrictive, aldosterone-secreting, and growth-promoting effects of angiotensin II. Unlike ACE inhibitors, ARBs do not affect bradykinin metabolism and therefore do not cause cough. Provides similar hemodynamic effects to ACE inhibitors through a different mechanism.":
    "アンジオテンシンII 1型（AT1）受容体を選択的に遮断し、アンジオテンシンIIによる血管収縮作用、アルドステロン分泌作用、成長促進作用を妨げます。ACE阻害薬とは異なり、ARBはブラジキニンの代謝に影響しないため、咳を引き起こしません。異なる機序で、ACE阻害薬と同様の血行動態作用をもたらします。",
    # Tianeptine / チアネプチン
    "μ-Opioid Receptor Agonist (Atypical Antidepressant)":
    "μオピオイド受容体作動薬（非定型抗うつ薬）",
    # Tianeptine / チアネプチン
    "Historically classified as a serotonin reuptake enhancer, but now understood to act primarily as a full agonist at μ-opioid receptors (MOR) and, more weakly, δ-opioid receptors. MOR activation in the mesolimbic system produces antidepressant, anxiolytic, and analgesic effects. Also modulates glutamatergic neurotransmission and neuroplasticity in the hippocampus and amygdala.":
    "歴史的にはセロトニン再取り込み促進薬に分類されてきましたが、現在では、主にμオピオイド受容体（MOR）の完全作動薬として、またより弱くδオピオイド受容体の完全作動薬として作用すると理解されています。中脳辺縁系におけるMORの活性化は、抗うつ作用、抗不安作用、鎮痛作用をもたらします。海馬と扁桃体におけるグルタミン酸神経伝達と神経可塑性も調節します。",
    # Meprobamate / メプロバメート
    "The precise mechanism of action of meprobamate has not been fully worked out. It is generally thought to act like benzodiazepines and barbiturates, as a positive allosteric modulator of the GABA receptor. Unlike barbiturates and benzodiazepines, animal studies show that meprobamate retains most of its effects even in the absence of gamma-aminobutyric acid, so it may also be a direct agonist of the GABA receptor. Other research indicates that meprobamate is also an adenosine reuptake inhibitor, which makes it quite unusual among hypnotics.":
    "メプロバメートの正確な作用機序は、完全には解明されていません。一般には、ベンゾジアゼピン系やバルビツール酸系と同様に、GABA受容体の陽性アロステリック調節薬として作用すると考えられています。ただし、動物試験では、バルビツール酸系やベンゾジアゼピン系とは異なり、γ-アミノ酪酸が存在しない状態でもメプロバメートの作用の大部分が保たれることが示されており、GABA受容体の直接的な作動薬でもある可能性があります。また、別の研究ではアデノシン再取り込み阻害薬でもあることが示されており、催眠薬の中ではかなり珍しい特徴といえます。",
    # Prazosin / プラゾシン
    "Blocks alpha-1 adrenergic receptors, relaxing blood vessel smooth muscle and lowering vascular resistance.":
    "α1アドレナリン受容体を遮断し、血管平滑筋を弛緩させて血管抵抗を低下させます。",
    # Levetiracetam / レベチラセタム
    "Binds the synaptic vesicle protein SV2A, modulating neurotransmitter release.":
    "シナプス小胞タンパク質SV2Aに結合し、神経伝達物質の放出を調節します。",
    # Diltiazem / ジルチアゼム、Verapamil / ベラパミル
    "Blocks L-type calcium channels in blood vessels and heart muscle, causing vasodilation and reduced heart contractility.":
    "血管および心筋のL型カルシウムチャネルを遮断し、血管を拡張させ、心収縮力を低下させます。",
    # Amoxicillin-Clavulanate
    "Amoxicillin blocks bacterial cell-wall synthesis, and clavulanate inhibits the beta-lactamase enzymes that break amoxicillin down.":
    "アモキシシリンは細菌の細胞壁合成を阻害し、クラブラン酸はアモキシシリンを分解するβ-ラクタマーゼを阻害します。",
    # Cariprazine / カリプラジン
    "D3-Preferring Dopamine Partial Agonist":
    "D3受容体優位のドパミン部分作動薬",
    # Cariprazine / カリプラジン
    "Partial agonist at dopamine D3 and D2 receptors with preferential affinity for D3 (roughly 5- to 10-fold). D3 occupancy in the mesolimbic pathway may particularly benefit negative symptoms, cognitive deficits, and anhedonia. Also a partial agonist at 5-HT1A and an antagonist at 5-HT2B (high affinity) and 5-HT2A receptors. An active metabolite has a very long half-life.":
    "ドパミンD3およびD2受容体の部分作動薬で、D3受容体により高い親和性を示します（およそ5〜10倍）。中脳辺縁系経路のD3受容体を占有することが、特に陰性症状、認知機能障害、アンヘドニア（快感消失）の改善に役立つ可能性があります。5-HT1A受容体の部分作動薬でもあり、5-HT2B受容体（高親和性）および5-HT2A受容体の拮抗薬でもあります。活性代謝物の一つは半減期が非常に長いです。",
    # Phenazopyridine / フェナゾピリジン
    "Acts locally on the urinary tract lining as it is excreted; its molecular target is not established.":
    "排泄される際に尿路の粘膜に局所的に作用します。分子標的は確立されていません。",
    # Agomelatine / アゴメラチン
    "Melatonin Receptor Agonist and 5-HT2C Antagonist":
    "メラトニン受容体作動薬・5-HT2C受容体拮抗薬",
    # Agomelatine / アゴメラチン
    "Agonizes melatonin MT1 and MT2 receptors, resynchronizing circadian rhythms and improving sleep architecture. Simultaneously antagonizes serotonin 5-HT2C receptors, which disinhibits norepinephrine and dopamine release in the prefrontal cortex. This dual mechanism provides antidepressant effects without the sexual dysfunction, weight gain, or discontinuation syndrome associated with serotonin reuptake inhibitors.":
    "メラトニンMT1およびMT2受容体に作動薬として作用し、概日リズムを再同調させ、睡眠構築を改善します。同時にセロトニン5-HT2C受容体に拮抗し、前頭前野でのノルアドレナリンとドパミンの放出を脱抑制します。この二重の機序により、セロトニン再取り込み阻害薬に伴う性機能障害、体重増加、中止後症候群を生じることなく、抗うつ作用をもたらします。",
    # Levonorgestrel / レボノルゲストレル、Norgestimate / ノルゲスチマート
    "Progestin that suppresses ovulation, thickens cervical mucus and alters the endometrium.":
    "排卵を抑制し、子宮頸管粘液の粘度を高め、子宮内膜を変化させるプロゲスチンです。",
    # Budesonide / ブデソニド
    "Budesonide is an anti-inflammatory corticosteroid that exhibits potent glucocorticoid activity and weak mineralocorticoid activity. In standard in vitro and animal models, budesonide has approximately a 200-fold higher affinity for the glucocorticoid receptor and a 1000-fold higher topical anti-inflammatory potency than cortisol (rat croton oil ear edema assay). As a measure of systemic activity, budesonide is 40 times more potent than cortisol when administered subcutaneously and 25 times more potent when administered orally in the rat thymus involution assay. The clinical significance of these findings is unknown. The activity of Pulmicort Respules is due to the parent drug, budesonide. In glucocorticoid receptor affinity studies, the 22R form was two times as active as the 22S epimer. In vitro studies indicated that the two forms of budesonide do not interconvert. The precise mechanism of corticosteroid actions on inflammation in asthma is not well known.":
    "ブデソニドは抗炎症作用を持つコルチコステロイドで、強力な糖質コルチコイド活性と弱い鉱質コルチコイド活性を示します。標準的なin vitroモデルおよび動物モデルでは、コルチゾールと比べて、糖質コルチコイド受容体への親和性が約200倍、局所抗炎症力価が1,000倍高いことが示されています（ラットのクロトン油誘発耳浮腫試験）。全身作用の指標となるラット胸腺退縮試験では、ブデソニドの力価はコルチゾールに対して皮下投与で40倍、経口投与で25倍です。これらの知見の臨床的意義は不明です。Pulmicort Respulesの活性は、親化合物であるブデソニドによるものです。糖質コルチコイド受容体への親和性を調べた試験では、22R体は22Sエピマーの2倍の活性を示しました。In vitro試験では、ブデソニドの2つの異性体は相互に変換しないことが示されています。喘息の炎症に対するコルチコステロイドの正確な作用機序は、十分にはわかっていません。",
    # Cathinone
    "Cathinone is transported into the neuron by DAT/NET and reverses the transporter, driving dopamine and noradrenaline efflux in the same manner as amphetamine. The β-keto substituent raises polarity and lowers blood-brain-barrier permeability, which is why the same intrinsic releasing potency reads as a weaker, shorter subjective effect. Serotonergic release is minor, so the profile is stimulant rather than entactogenic. Natural khat contains the (S)-(−) enantiomer, the more active of the two.":
    "カチノンはDAT／NETによってニューロン内に取り込まれ、トランスポーターを逆向きに作動させることで、アンフェタミンと同じ様式でドパミンとノルアドレナリンの放出を促します。β-ケト置換基が極性を高め、血液脳関門の透過性を下げるため、固有の放出作用の強さは同じでも、主観的な作用はより弱く短く感じられます。セロトニンの放出はわずかであり、エンタクトゲンというより精神刺激薬としての特徴を示します。天然のチャットには、2つの鏡像異性体のうち活性の高い(S)-(−)体が含まれています。",
    # 3,4-Methylenedioxyamphetamine / 3,4-メチレンジオキシアンフェタミン
    "Serotonin-Predominant Monoamine Releasing Agent":
    "セロトニン優位のモノアミン放出薬",
    # 3,4-Methylenedioxyamphetamine / 3,4-メチレンジオキシアンフェタミン
    "A monoamine releasing agent with strong serotonergic predominance, releasing serotonin, dopamine, and norepinephrine via transporter reversal. Also a direct agonist at 5-HT2A (and 5-HT2B/5-HT2C) receptors; this direct 5-HT2A agonism gives it more pronounced psychedelic effects than MDMA, alongside empathogenic effects from serotonin release.":
    "セロトニン作動性が強く優位なモノアミン放出薬で、トランスポーターを逆向きに作動させてセロトニン、ドパミン、ノルアドレナリンを放出させます。5-HT2A受容体（および5-HT2B／5-HT2C受容体）の直接的な作動薬でもあります。この5-HT2A受容体への直接的な作動作用により、セロトニン放出による共感作用に加えて、MDMAよりも顕著なサイケデリック作用を示します。",
    # Clarithromycin / クラリスロマイシン
    "Inhibits bacterial protein synthesis by binding the 50S ribosomal subunit.":
    "細菌リボソームの50Sサブユニットに結合し、細菌のタンパク質合成を阻害します。",
    # Sulfamethoxazole-Trimethoprim
    "Sulfamethoxazole blocks bacterial folic acid synthesis by competing with PABA, and trimethoprim inhibits the enzyme dihydrofolate reductase in the same pathway.":
    "スルファメトキサゾールはPABAと競合して細菌の葉酸合成を阻害し、トリメトプリムは同じ経路にあるジヒドロ葉酸還元酵素を阻害します。",
    # A-pvp、MDPV / メチレンジオキシピロバレロン、MDPHP、Pyrovalerone / ピロバレロン ほか1件
    "Dopamine–Norepinephrine Reuptake Inhibitor (Pyrovalerone Cathinone)":
    "ドパミン・ノルアドレナリン再取り込み阻害薬（ピロバレロン系カチノン）",
    # A-pvp、MDPV / メチレンジオキシピロバレロン、MDPHP、Pyrovalerone / ピロバレロン ほか1件
    "A pyrrolidine cathinone that potently blocks the dopamine and norepinephrine transporters (DAT/NET) without releasing monoamines and with little serotonergic activity. The strong, long-lasting rise in dopamine and norepinephrine is intensely stimulating and carries a high risk of compulsive redosing.":
    "ピロリジン系カチノンで、ドパミントランスポーターとノルアドレナリントランスポーター（DAT／NET）を強力に阻害します。モノアミンは放出させず、セロトニン作動性の活性もほとんどありません。ドパミンとノルアドレナリンが強く長時間にわたって上昇するため、刺激作用が非常に強く、強迫的な追加使用のリスクが高いです。",
    # Pramipexole / プラミペキソール
    "Activates dopamine D2 and D3 receptors in the brain.":
    "脳内のドパミンD2およびD3受容体を活性化します。",
    # Fluorouracil / フルオロウラシル
    "Converted to FdUMP, FUTP and FdUTP, inhibiting thymidylate synthase and incorporating into RNA and DNA.":
    "FdUMP、FUTP、FdUTPに変換され、チミジル酸合成酵素を阻害するとともに、RNAとDNAに取り込まれます。",
    # Varenicline
    "Partially activates alpha-4-beta-2 nicotinic acetylcholine receptors while blocking nicotine from binding there.":
    "α4β2ニコチン性アセチルコリン受容体を部分的に活性化すると同時に、ニコチンがその受容体に結合するのを妨げます。",
    # Phenytoin / フェニトイン
    "Blocks voltage-gated sodium channels in neurons, limiting repetitive firing.":
    "ニューロンの電位依存性ナトリウムチャネルを遮断し、反復性の発火を抑えます。",
    # Nifedipine / ニフェジピン
    "Blocks calcium channels in vascular and heart muscle, causing blood vessels to widen.":
    "血管および心筋のカルシウムチャネルを遮断し、血管を拡張させます。",
    # 5-Hydroxytryptophan / 5-ヒドロキシトリプトファン
    "Serotonin Precursor":
    "セロトニン前駆体",
    # 5-Hydroxytryptophan / 5-ヒドロキシトリプトファン
    "The immediate biosynthetic precursor to serotonin (5-HT). Crosses the blood-brain barrier and is converted to serotonin by aromatic L-amino acid decarboxylase (AADC), bypassing the rate-limiting tryptophan hydroxylase step that gates serotonin synthesis from tryptophan. Increases central serotonin synthesis. Should not be combined with serotonergic agents due to serotonin syndrome risk.":
    "セロトニン（5-HT）生合成の直接の前駆体です。血液脳関門を通過し、芳香族L-アミノ酸脱炭酸酵素（AADC）によってセロトニンに変換されます。これにより、トリプトファンからのセロトニン合成を制限しているトリプトファン水酸化酵素の律速段階を迂回します。中枢でのセロトニン合成を増加させます。セロトニン症候群のリスクがあるため、セロトニン作用薬と併用すべきではありません。",
    # Yohimbine / ヨヒンビン
    "Yohimbine mainly blocks alpha-2 adrenergic receptors, raising norepinephrine release by removing the presynaptic autoreceptor brake on it. Blockade of alpha-2 adrenergic receptors raises blood pressure, releases insulin, and lowers blood glucose levels. Yohimbine also blocks alpha-1 adrenergic receptors, albeit with lower affinity. It also weakly inhibits monoamine oxidase.\n\nAt higher concentrations, yohimbine acts as an antagonist at dopamine D2 and D3 receptors, serotonin 5-HT1A, 5-HT1B, and 5-HT2A receptors, and as a partial agonist at 5-HT1A receptors.":
    "ヨヒンビンは主にα2アドレナリン受容体を遮断し、シナプス前自己受容体によるノルアドレナリン放出の抑制を取り除くことで、その放出を増加させます。α2アドレナリン受容体の遮断は、血圧を上昇させ、インスリンを放出させ、血糖値を低下させます。また、親和性はより低いものの、α1アドレナリン受容体も遮断します。モノアミン酸化酵素も弱く阻害します。\n\nより高い濃度では、ドパミンD2およびD3受容体、セロトニン5-HT1A、5-HT1B、5-HT2A受容体の拮抗薬として、また5-HT1A受容体の部分作動薬として作用します。",
    # Dexmedetomidine / デクスメデトミジン
    "Relatively selective alpha-2 adrenergic receptor agonist with sedative properties.":
    "鎮静作用を持つ、比較的選択性の高いα2アドレナリン受容体作動薬です。",
    # 1,4-Butanediol / 1,4-ブタンジオール、GBL / γ-ブチロラクトン
    "Prodrug → GHB (GABA-B Agonist)":
    "プロドラッグ → GHB（GABA-B受容体作動薬）",
    # 1,4-Butanediol / 1,4-ブタンジオール
    "A prodrug converted to GHB via alcohol dehydrogenase and aldehyde dehydrogenase. The active form acts on GHB and GABA-B receptors. Onset and duration depend on hepatic enzyme activity; co-ingestion with ethanol competitively inhibits ADH-mediated conversion, unpredictably delaying and prolonging effects.":
    "アルコール脱水素酵素とアルデヒド脱水素酵素によってGHBに変換されるプロドラッグです。活性体はGHB受容体とGABA-B受容体に作用します。作用の発現と持続時間は肝臓の酵素活性に左右されます。エタノールを同時に摂取すると、ADHによる変換が競合的に阻害され、作用の発現が予測できない形で遅れ、持続時間も長くなります。",
    # Piracetam / ピラセタム
    "The mechanism of action of piracetam, like that of racetams in general, is not yet fully understood. The drug affects neuronal and vascular function and influences cognitive function, but does not act as a sedative or stimulant. Piracetam is a positive allosteric modulator of AMPA receptors. It is hypothesized to act on ion channels or ion carriers, resulting in increased neuronal excitability. GABA brain metabolism and GABA receptors are not affected by piracetam.\n\nAmong its other effects, it has been found to increase blood flow and oxygen consumption in certain brain regions, though this may be a secondary consequence of increased brain activity rather than the drug's primary action or mechanism. Piracetam also improves the function of the neurotransmitter acetylcholine via muscarinic cholinergic (ACh) receptors, which are associated with memory processes.\n\nAlthough the precise mechanism remains incompletely understood, it is this combination of multiple complex actions that accounts for piracetam's nootropic effects.":
    "ピラセタムの作用機序は、ラセタム系全般と同様に、まだ完全には解明されていません。神経機能と血管機能に作用し、認知機能に影響を与えますが、鎮静薬や刺激薬としては作用しません。ピラセタムはAMPA受容体の陽性アロステリック調節薬です。イオンチャネルまたはイオン輸送体に作用し、その結果としてニューロンの興奮性を高めるという仮説があります。脳内のGABA代謝とGABA受容体は、ピラセタムの影響を受けません。\n\nそのほかの作用として、特定の脳領域で血流と酸素消費量を増加させることがわかっていますが、これは薬の主要な作用や機序ではなく、脳活動の増加による二次的な結果である可能性があります。また、ピラセタムは、記憶の過程に関わるムスカリン性コリン作動性（ACh）受容体を介して、神経伝達物質アセチルコリンの機能を改善します。\n\n正確な機序は依然として完全には理解されていませんが、こうした複数の複雑な作用の組み合わせが、ピラセタムのヌートロピック作用をもたらしています。",
    # Clomiphene / クロミフェン
    "Competes with estrogen for estrogen-receptor binding sites, raising the release of pituitary gonadotropins.":
    "エストロゲン受容体の結合部位でエストロゲンと競合し、下垂体からのゴナドトロピン放出を増加させます。",
    # Brexpiprazole / ブレクスピプラゾール
    "Serotonin-Dopamine Activity Modulator (D2 Partial Agonist)":
    "セロトニン・ドパミン活性調節薬（D2受容体部分作動薬）",
    # Brexpiprazole / ブレクスピプラゾール
    "A partial agonist at dopamine D2 and serotonin 5-HT1A receptors and an antagonist at 5-HT2A receptors. Relative to aripiprazole, has lower intrinsic activity at D2 (more antagonist-like) and stronger 5-HT1A partial agonism, which may reduce akathisia and improve tolerability.":
    "ドパミンD2およびセロトニン5-HT1A受容体の部分作動薬で、5-HT2A受容体の拮抗薬です。アリピプラゾールと比べて、D2受容体での固有活性が低く（より拮抗薬に近い）、5-HT1A受容体への部分作動作用が強いため、アカシジアが少なく、忍容性が改善する可能性があります。",
    # Oxcarbazepine / オクスカルバゼピン
    "A keto derivative of carbamazepine that blocks voltage-gated sodium channels in their inactivated state. Largely a prodrug, rapidly reduced to its active metabolite licarbazepine (monohydroxy derivative, MHD), which carries most of the activity. Compared with carbamazepine it has a more favorable interaction profile owing to weaker hepatic enzyme induction and no epoxide metabolite.":
    "カルバマゼピンのケト誘導体で、不活性化状態の電位依存性ナトリウムチャネルを遮断します。大部分はプロドラッグとして働き、速やかに還元されて活性代謝物リカルバゼピン（モノヒドロキシ誘導体、MHD）になり、これが活性のほとんどを担います。カルバマゼピンと比べて、肝酵素の誘導が弱く、エポキシド代謝物を生じないため、薬物相互作用の面でより有利です。",
    # Oxycodone-Acetaminophen
    "Oxycodone activates mu-opioid receptors, and acetaminophen reduces prostaglandin synthesis in the brain.":
    "オキシコドンはμオピオイド受容体を活性化し、アセトアミノフェンは脳内のプロスタグランジン合成を抑制します。",
    # Letrozole / レトロゾール
    "Nonsteroidal (type II/triazole) aromatase inhibitor; competitive and reversible CYP19 inhibitor.":
    "非ステロイド性（II型／トリアゾール系）アロマターゼ阻害薬で、CYP19を競合的かつ可逆的に阻害します。",
    # Letrozole / レトロゾール
    "Competitively and reversibly inhibits CYP19 (aromatase), reducing estradiol synthesis by 75–95% at 2.5 mg/day. No effect on adrenal steroidogenesis at therapeutic doses. Selectivity >10,000× for aromatase over other CYPs. FDA-approved for breast cancer. WADA S4.1 prohibited in sport. CYP3A4 and CYP2A6 metabolism.":
    "CYP19（アロマターゼ）を競合的かつ可逆的に阻害し、2.5 mg／日でエストラジオールの合成を75〜95%減少させます。治療用量では副腎でのステロイド合成に影響しません。アロマターゼに対する選択性は、他のCYPの10,000倍を超えます。乳がんの治療薬としてFDAに承認されています。WADAの分類S4.1により、スポーツでの使用は禁止されています。CYP3A4とCYP2A6で代謝されます。",
    # 25I-NBOMe
    "Full 5-HT2A Receptor Agonist (High Potency)":
    "5-HT2A受容体完全作動薬（高力価）",
    # 25I-NBOMe
    "An N-benzylmethoxy (NBOMe) phenethylamine that acts as a highly potent full agonist at serotonin 5-HT2A receptors. Its very high 5-HT2A potency is associated with a steep dose-response curve and a narrow margin of safety, with risk of seizures and vasoconstriction that exceeds that of classical psychedelics.":
    "N-ベンジルメトキシ（NBOMe）フェネチルアミンで、セロトニン5-HT2A受容体の非常に強力な完全作動薬として作用します。5-HT2A受容体に対する効力が極めて高いことは、急峻な用量反応曲線と狭い安全域に関連しており、けいれんや血管収縮のリスクは古典的サイケデリックを上回ります。",
    # Selegiline / セレギリン
    "Selective MAO-B Inhibitor":
    "選択的MAO-B阻害薬",
    # Selegiline / セレギリン
    "Selectively inhibits monoamine oxidase B (MAO-B), which preferentially metabolizes dopamine and phenylethylamine in the brain. At selective doses, increases dopamine availability without significantly affecting serotonin or norepinephrine metabolism, and without requiring dietary tyramine restriction. At higher doses, selectivity is lost and MAO-A is also inhibited.":
    "脳内で主にドパミンとフェネチルアミンを代謝するモノアミン酸化酵素B（MAO-B）を選択的に阻害します。選択性が保たれる用量では、セロトニンやノルアドレナリンの代謝に大きな影響を与えずに、利用可能なドパミンを増加させ、食事中のチラミンを制限する必要もありません。より高い用量では選択性が失われ、MAO-Aも阻害されます。",
    # Ropinirole / ロピニロール
    "Activates dopamine D2 receptors in the brain.":
    "脳内のドパミンD2受容体を活性化します。",
    # Flibanserin / フリバンセリン
    "Activates serotonin 5-HT1A receptors while blocking 5-HT2A receptors.":
    "セロトニン5-HT1A受容体を活性化し、同時に5-HT2A受容体を遮断します。",
    # Alpha-Lipoic Acid / α-リポ酸
    "Mitochondrial Enzyme Cofactor; Lipoic/Dihydrolipoic Acid Redox Pair":
    "ミトコンドリア酵素の補因子、リポ酸／ジヒドロリポ酸の酸化還元対",
    # Alpha-Lipoic Acid / α-リポ酸
    "As lipoamide on mitochondrial enzymes, R-lipoic acid is the cofactor of pyruvate and 2-oxoglutarate dehydrogenases and of glycine cleavage; the body seems to make enough itself. Supplements are free lipoic acid, usually racemic, which cells reduce to dihydrolipoic acid; taken by mouth it may not serve as the cofactor. The pair scavenges oxidants in chemical and cell systems, but free lipoic acid leaves tissues quickly, so a direct antioxidant role is questioned; cell and animal work points to Nrf2, AMPK and PI3K signaling. In type 2 diabetes a small pilot found 27% more insulin-stimulated glucose disposal than placebo; pooled trials found glucose-marker changes below clinical importance.":
    "R体のα-リポ酸は、ミトコンドリア酵素上のリポアミドとして、ピルビン酸脱水素酵素、2-オキソグルタル酸脱水素酵素、グリシン開裂系の補因子となります。体内で十分な量が作られているようです。サプリメントに含まれるのは遊離のリポ酸で、通常はラセミ体です。細胞はこれをジヒドロリポ酸に還元しますが、経口で摂取したものは補因子として働かない可能性があります。この酸化還元対は化学系や細胞系で酸化物質を消去しますが、遊離リポ酸は組織から速やかに失われるため、直接的な抗酸化作用の役割は疑問視されています。細胞および動物の研究では、Nrf2、AMPK、PI3Kのシグナル伝達が関わることが示唆されています。2型糖尿病では、小規模な予備試験でインスリン刺激下のグルコース処理量がプラセボより27%多いことが認められましたが、複数の試験を統合した解析では、血糖指標の変化は臨床的に重要とされる水準を下回りました。",
    # Thujone / ツジョン
    "Thujone is a GABAA receptor antagonist — more specifically, a competitive GABAA receptor antagonist. Because it inhibits the activation of GABA receptors, neurons fire more readily, which can trigger muscle spasms and convulsions. This interaction with GABAA receptors is specific to α-thujone.":
    "ツジョンはGABAA受容体拮抗薬で、より正確には競合的GABAA受容体拮抗薬です。GABA受容体の活性化を阻害するため、ニューロンが発火しやすくなり、筋肉のけいれんや全身のけいれんを引き起こすことがあります。このGABAA受容体との相互作用は、α-ツジョンに特有のものです。",
    # Vilazodone / ビラゾドン
    "SSRI and 5-HT1A Partial Agonist":
    "SSRI・5-HT1A受容体部分作動薬",
    # Vilazodone / ビラゾドン
    "Combines serotonin reuptake inhibition (SERT blockade) with partial agonism at serotonin 5-HT1A receptors. The 5-HT1A partial agonism may accelerate the onset of action by partially bypassing the delayed desensitization of presynaptic autoreceptors required by pure SSRIs, and may produce fewer sexual side effects.":
    "セロトニン再取り込み阻害（SERT遮断）と、セロトニン5-HT1A受容体への部分作動作用を併せ持ちます。純粋なSSRIでは、効果の発現までにシナプス前自己受容体の遅れて生じる脱感作が必要ですが、5-HT1A受容体への部分作動作用がこれを部分的に迂回し、効き始めを早める可能性があります。また、性機能に関する副作用が少ない可能性もあります。",
    # Norethisterone / ノルエチステロン
    "Progestin that suppresses ovulation, thickens cervical mucus, lowers the midcycle LH and FSH peaks, and alters the endometrium.":
    "排卵を抑制し、子宮頸管粘液の粘度を高め、月経周期中間期のLHおよびFSHのピークを低下させ、子宮内膜を変化させるプロゲスチンです。",
    # Cefuroxime / セフロキシム
    "Cefuroxime is a bactericidal agent that acts by inhibition of bacterial cell wall synthesis. Cefuroxime has activity in the presence of some beta-lactamases, both penicillinases and cephalosporinases, of Gram-negative and Gram-positive bacteria.":
    "セフロキシムは、細菌の細胞壁合成を阻害することで作用する殺菌性の薬剤です。グラム陰性菌およびグラム陽性菌が産生する一部のβ-ラクタマーゼ（ペニシリナーゼとセファロスポリナーゼの両方）の存在下でも活性を示します。",
    # Dextropropoxyphene / プロポキシフェン
    "Opioids produce their effects by binding to and activating μ-opioid receptors. This occurs because opioids structurally mimic endogenous endorphins that are naturally present in the body and that likewise act on the μ-opioid receptor system. This structural mimicry of natural endorphins accounts for opioids' physical euphoria, analgesia, and anxiolytic effects. This is because endorphins are responsible for reducing pain, inducing drowsiness, and producing pleasure. They are released during pain, vigorous exercise, orgasm, or general excitement.\n\nUnlike most opioids, dextropropoxyphene is also a weak serotonin reuptake inhibitor and a potent nicotinic acetylcholine receptor antagonist. Dextropropoxyphene has a bioavailability of approximately 40% and is metabolized by the cytochrome P450 3A4 enzyme. The enantiomer levopropoxyphene lacks analgesic activity but retains cough suppressant effects.":
    "オピオイドは、μオピオイド受容体に結合して活性化することで作用します。これは、体内に自然に存在し、同じくμオピオイド受容体系に作用する内因性エンドルフィンと、オピオイドの構造が似ているためです。天然のエンドルフィンを構造的に模倣することが、オピオイドの身体的多幸感、鎮痛作用、抗不安作用をもたらします。エンドルフィンには、痛みを和らげ、眠気を誘い、快感を生み出す働きがあるためです。エンドルフィンは、痛み、激しい運動、オーガズム、または全般的な興奮の際に放出されます。\n\nほとんどのオピオイドとは異なり、デキストロプロポキシフェンは弱いセロトニン再取り込み阻害薬であり、強力なニコチン性アセチルコリン受容体拮抗薬でもあります。バイオアベイラビリティは約40%で、シトクロムP450 3A4酵素によって代謝されます。鏡像異性体のレボプロポキシフェンには鎮痛作用はありませんが、鎮咳作用は保たれています。",
    # GBL / γ-ブチロラクトン
    "A prodrug rapidly converted to GHB (gamma-hydroxybutyrate) by peripheral lactonases. The active form acts as an agonist at GHB receptors and GABA-B receptors. Faster onset than oral GHB owing to more rapid absorption and conversion, but carries the same steep dose-response curve and overdose risk.":
    "末梢のラクトナーゼによって速やかにGHB（γ-ヒドロキシ酪酸）に変換されるプロドラッグです。活性体は、GHB受容体とGABA-B受容体の作動薬として作用します。吸収と変換がより速いため、経口のGHBよりも効き始めが速い一方、急峻な用量反応曲線と過剰摂取のリスクは同じです。",
    # Pioglitazone / ピオグリタゾン、Rosiglitazone / ロシグリタゾン
    "Activates PPAR-gamma receptors, increasing peripheral insulin sensitivity.":
    "PPARγ受容体を活性化し、末梢のインスリン感受性を高めます。",
    # Azelastine / アゼラスチン
    "Blocks histamine at peripheral H1 receptors, reducing nasal allergy symptoms.":
    "末梢のH1受容体でヒスタミンを遮断し、鼻のアレルギー症状を軽減します。",
    # Phenylpiracetam、Aniracetam / アニラセタム、Oxiracetam / オキシラセタム、Fasoracetam / ファソラセタム ほか2件
    "Racetam Nootropic (Glutamatergic/Cholinergic Modulator)":
    "ラセタム系ヌートロピック（グルタミン酸作動性／コリン作動性調節薬）",
    # Phenylpiracetam、Aniracetam / アニラセタム、Oxiracetam / オキシラセタム、Fasoracetam / ファソラセタム ほか2件
    "Exact mechanism not fully established. Modulates AMPA-type glutamate receptors (positive allosteric modulation), enhancing glutamatergic neurotransmission and synaptic plasticity. May also increase acetylcholine turnover and improve cerebral blood flow. Individual racetams vary in their receptor selectivity and additional mechanisms.":
    "正確な作用機序は完全には確立されていません。AMPA型グルタミン酸受容体を調節し（正のアロステリック調節）、グルタミン酸作動性神経伝達とシナプス可塑性を高めます。アセチルコリンの代謝回転を増加させ、脳血流を改善する可能性もあります。受容体選択性やその他の機序は、個々のラセタムによって異なります。",
    # Lacosamide / ラコサミド
    "Enhances slow inactivation of voltage-gated sodium channels, stabilizing overactive neurons; also binds CRMP2.":
    "電位依存性ナトリウムチャネルの緩徐な不活性化を促進し、過剰に活動するニューロンを安定化させます。CRMP2にも結合します。",
    # Bisacodyl / ビサコジル、Senna
    "Stimulates colon muscle contractions and increases water content in the stool.":
    "結腸の筋収縮を刺激し、便の水分量を増やします。",
    # Ticagrelor / チカグレロル
    "Reversibly blocks the P2Y12 receptor on platelets, reducing platelet activation and aggregation.":
    "血小板のP2Y12受容体を可逆的に遮断し、血小板の活性化と凝集を抑制します。",
    # Rizatriptan / リザトリプタン、Eletriptan / エレトリプタン
    "Serotonin 5-HT1B/1D Receptor Agonist (Triptan)":
    "セロトニン5-HT1B／1D受容体作動薬（トリプタン系）",
    # Rizatriptan / リザトリプタン、Eletriptan / エレトリプタン
    "Selectively activates serotonin 5-HT1B receptors on cranial blood vessels (causing vasoconstriction of dilated meningeal arteries) and 5-HT1D receptors on trigeminal nerve terminals (inhibiting release of vasoactive neuropeptides including CGRP and substance P). This dual action reverses the pathophysiology of migraine: vasodilation and neurogenic inflammation.":
    "頭蓋血管のセロトニン5-HT1B受容体（拡張した髄膜動脈を収縮させる）と、三叉神経終末の5-HT1D受容体（CGRPやサブスタンスPなどの血管作動性神経ペプチドの放出を抑制する）を選択的に活性化します。この二重の作用により、片頭痛の病態生理である血管拡張と神経原性炎症を打ち消します。",
    # Sitagliptin / シタグリプチン、Linagliptin / リナグリプチン、Saxagliptin、Alogliptin / アログリプチン
    "Inhibits the enzyme DPP-4, raising incretin hormone levels and increasing insulin secretion.":
    "DPP-4という酵素を阻害し、インクレチンホルモンの濃度を高めてインスリン分泌を増加させます。",
    # SLU-PP-332
    "Pan-ERR agonist (ERRα/ERRβ/ERRγ); recruits PGC-1α → mitochondrial biogenesis and fatty acid oxidation.":
    "汎ERR作動薬です（ERRα／ERRβ／ERRγ）。PGC-1αを動員し、ミトコンドリア生合成と脂肪酸酸化を促進します。",
    # SLU-PP-332
    "Small molecule pan-estrogen-related receptor agonist with highest potency at ERRα; recruits PGC-1α coactivator to increase mitochondrial biogenesis, fatty acid oxidation, and OXPHOS gene expression. Increases Type IIa muscle fibers and exercise endurance in mice. ERRα-dependent mechanism confirmed by knockout. No human studies; poor drug-like properties (no published oral bioavailability in humans).":
    "低分子の汎エストロゲン関連受容体（ERR）作動薬で、ERRαに対する効力が最も高いです。コアクチベーターであるPGC-1αを動員し、ミトコンドリア生合成、脂肪酸酸化、OXPHOS遺伝子の発現を増加させます。マウスではIIa型筋線維と運動持久力を増加させます。ERRα依存性の機序であることは、ノックアウトによって確認されています。ヒトでの研究はなく、薬物としての性質も良好ではありません（ヒトでの経口バイオアベイラビリティは公表されていません）。",
    # Enalapril / エナラプリル
    "Hydrolyzed to enalaprilat, which inhibits angiotensin-converting enzyme and lowers plasma angiotensin II and aldosterone.":
    "加水分解されてエナラプリラートになり、これがアンジオテンシン変換酵素を阻害して、血漿中のアンジオテンシンIIとアルドステロンを低下させます。",
    # Bicalutamide / ビカルタミド
    "Non-steroidal androgen receptor inhibitor, competitively binding cytosolic androgen receptors in target tissue.":
    "非ステロイド性のアンドロゲン受容体阻害薬で、標的組織の細胞質内アンドロゲン受容体に競合的に結合します。",
    # Mesalazine / メサラジン
    "Acts locally on intestinal mucosa, blocking production of cyclooxygenase and lipoxygenase arachidonic acid metabolites.":
    "腸粘膜に局所的に作用し、シクロオキシゲナーゼおよびリポキシゲナーゼによるアラキドン酸代謝物の産生を阻害します。",
    # CDP-Choline / CDP-コリン
    "Cholinergic Precursor and Membrane Phospholipid Source":
    "コリン作動性前駆体・膜リン脂質の供給源",
    # CDP-Choline / CDP-コリン
    "An endogenous intermediate in phosphatidylcholine synthesis. Supplies both choline (for acetylcholine synthesis) and cytidine (converted to uridine, which supports synaptic membrane phospholipid formation via the Kennedy pathway). Chronic exposure is associated with modest, indirect increases in striatal dopamine receptor density and dopamine release, in addition to cholinergic effects. Supports neuronal membrane integrity and repair.":
    "ホスファチジルコリン合成の内因性中間体です。コリン（アセチルコリンの合成に使われる）とシチジン（ウリジンに変換され、ケネディ経路を介したシナプス膜リン脂質の形成を支える）の両方を供給します。長期的な使用は、コリン作動性の作用に加えて、線条体のドパミン受容体密度とドパミン放出の軽度かつ間接的な増加に関連しています。神経細胞膜の完全性と修復を支えます。",
    # CDP-Choline / CDP-コリン
    "CDP-choline breaks down into two key components: choline and cytidine. Choline and its metabolites are primarily used for three important physiological purposes: maintaining the structural integrity of cell membranes, participating in cell membrane signaling, and supporting cholinergic neurotransmission (i.e., the synthesis of acetylcholine). This process essentially allows acetylcholine to accumulate to higher levels than would otherwise occur. Because acetylcholine is involved in memory function, this may partly explain the compound's nootropic effects.\n\nCytidine is the second metabolite and is a key intermediate in the synthesis of uridine, which in turn increases the efficiency of phosphatidylcholine synthesis. Uridine supplementation also appears to enhance dopamine release from activated neurons without meaningfully affecting baseline dopamine levels. This may explain the improvements in spatial short-term memory, recognition, recall, attention, and executive function observed with long-term supplementation.":
    "CDP-コリンは、コリンとシチジンという2つの主要な成分に分解されます。コリンとその代謝物は、主に3つの重要な生理的目的に使われます。すなわち、細胞膜の構造的完全性の維持、細胞膜シグナル伝達への関与、コリン作動性神経伝達の維持（アセチルコリンの合成）です。この過程により、アセチルコリンは実質的に、本来よりも高い濃度まで蓄積できるようになります。アセチルコリンは記憶機能に関わっているため、これがこの化合物のヌートロピック作用の一部を説明している可能性があります。\n\nシチジンは第2の代謝物で、ウリジン合成の重要な中間体です。ウリジンは、ホスファチジルコリン合成の効率を高めます。また、ウリジンの補給は、ドパミンの基礎濃度に大きな影響を与えずに、活性化したニューロンからのドパミン放出を高めるようです。これが、長期的な補給でみられる空間的短期記憶、再認、想起、注意、実行機能の改善を説明している可能性があります。",
    # Dabigatran / ダビガトラン
    "Directly inhibits thrombin, blocking a step in the blood clotting cascade.":
    "トロンビンを直接阻害し、血液凝固カスケードの一段階を遮断します。",
    # Orphenadrine / オルフェナドリン
    "Blocks muscarinic acetylcholine receptors and NMDA receptors in the central nervous system, and blocks histamine H1 receptors.":
    "中枢神経系のムスカリン性アセチルコリン受容体とNMDA受容体を遮断し、ヒスタミンH1受容体も遮断します。",
    # Salvinorin A
    "Selective κ-Opioid Receptor Agonist (Salvinorin A)":
    "選択的κオピオイド受容体作動薬（サルビノリンA）",
    # Salvinorin A
    "The active compound, salvinorin A, is a structurally unique non-nitrogenous terpenoid that acts as a highly potent and selective agonist at κ-opioid receptors (KOR). Unlike virtually all other known psychoactive compounds, it has no significant activity at serotonin 5-HT2A receptors. KOR activation in the claustrum and prefrontal cortex produces intensely dissociative and hallucinatory effects.":
    "活性成分のサルビノリンAは、窒素を含まない、構造的に独特なテルペノイドで、κオピオイド受容体（KOR）の非常に強力かつ選択的な作動薬として作用します。知られている他のほぼすべての精神作用物質とは異なり、セロトニン5-HT2A受容体には顕著な活性を示しません。前障と前頭前野でのKORの活性化により、強烈な解離作用と幻覚作用が生じます。",
    # Cefazolin / セファゾリン
    "Cefazolin is an antibacterial drug.":
    "セファゾリンは抗菌薬です。",
    # Docusate
    "Reduces stool surface tension, letting water and fat mix in to soften the stool.":
    "便の表面張力を低下させ、水分と脂肪を混ざりやすくして便を軟らかくします。",
    # Tocilizumab / トシリズマブ
    "Binds soluble and membrane-bound IL-6 receptors, inhibiting IL-6-mediated signaling.":
    "可溶性および膜結合型のIL-6受容体に結合し、IL-6を介するシグナル伝達を阻害します。",
    # Methcathinone / メトカチノン
    "Norepinephrine–Dopamine Releasing Agent (Substituted Cathinone)":
    "ノルアドレナリン・ドパミン放出薬（置換カチノン系）",
    # Methcathinone / メトカチノン
    "A β-keto amphetamine that enters norepinephrine and dopamine nerve terminals through their transporters and reverses them, releasing both catecholamines with equal potency. Release at the serotonin transporter takes four orders of magnitude more drug, so the effect is a catecholamine-dominant stimulant rather than an entactogen.":
    "β-ケトアンフェタミンの一つで、トランスポーターを通ってノルアドレナリン神経終末とドパミン神経終末に入り、トランスポーターを逆向きに作動させて、両方のカテコールアミンを同等の効力で放出させます。セロトニントランスポーターでの放出には4桁多い薬物量が必要なため、作用はエンタクトゲンではなく、カテコールアミン優位の精神刺激薬としてのものになります。",
    # Ramelteon / ラメルテオン
    "Activates melatonin MT1 and MT2 receptors.":
    "メラトニンMT1およびMT2受容体を活性化します。",
    # JWH-018、Nabilone / ナビロン、分類 Cannabinoid
    "Cannabinoid CB1/CB2 Receptor Agonist":
    "カンナビノイドCB1／CB2受容体作動薬",
    # JWH-018、Nabilone / ナビロン、分類 Cannabinoid
    "Acts as an agonist at cannabinoid CB1 receptors in the central nervous system and CB2 receptors in immune tissues. CB1 activation inhibits adenylyl cyclase and modulates ion channels via Gi/Go proteins, reducing neurotransmitter release (particularly GABA and glutamate) in brain regions involved in reward, memory, coordination, and pain perception.":
    "中枢神経系のカンナビノイドCB1受容体と、免疫組織のCB2受容体に作動薬として作用します。CB1受容体の活性化は、Gi／Goタンパク質を介してアデニル酸シクラーゼを阻害し、イオンチャネルを調節します。これにより、報酬、記憶、協調運動、痛みの知覚に関わる脳領域で、神経伝達物質（特にGABAとグルタミン酸）の放出が減少します。",
    # Pravastatin / プラバスタチンナトリウム、Pitavastatin / ピタバスタチン、Fluvastatin / フルバスタチン
    "Inhibits HMG-CoA reductase, reducing cholesterol synthesis in the liver.":
    "HMG-CoA還元酵素を阻害し、肝臓でのコレステロール合成を減少させます。",
    # Pravastatin / プラバスタチンナトリウム
    "Pravastatin is a reversible inhibitor of 3-hydroxy-3-methylglutaryl-coenzyme A (HMG-CoA) reductase, the enzyme that catalyzes the conversion of HMG-CoA to mevalonate, an early and rate limiting step in the biosynthetic pathway for cholesterol. In addition, pravastatin reduces VLDL and TG and increases HDL-C.":
    "プラバスタチンは、3-ヒドロキシ-3-メチルグルタリルCoA（HMG-CoA）還元酵素の可逆的な阻害薬です。この酵素は、コレステロール生合成経路の初期の律速段階である、HMG-CoAからメバロン酸への変換を触媒します。さらに、プラバスタチンはVLDLとTGを減少させ、HDL-Cを増加させます。",
    # Insulin glargine / インスリングラルギン、Insulin aspart、Insulin lispro / インスリンリスプロ、Insulin degludec / インスリン デグルデク ほか2件
    "Binds insulin receptors, increasing glucose uptake into muscle and fat and reducing glucose production by the liver.":
    "インスリン受容体に結合し、筋肉と脂肪へのグルコースの取り込みを増やし、肝臓でのグルコース産生を減らします。",
    # Lenalidomide / レナリドミド
    "Binds cereblon in a cullin-RING E3 ubiquitin ligase complex, targeting Aiolos, Ikaros and CK1-alpha for degradation.":
    "カリン-RING型E3ユビキチンリガーゼ複合体のセレブロンに結合し、Aiolos、Ikaros、CK1αを分解へ導きます。",
    # Oxymorphone / オキシモルホン、Sufentanil / スフェンタニル
    "μ-Opioid Receptor (MOR) Full Agonist":
    "μオピオイド受容体（MOR）完全作動薬",
    # Oxymorphone / オキシモルホン、Sufentanil / スフェンタニル
    "Acts as a full agonist at μ-opioid receptors (MOR), G-protein coupled receptors distributed throughout the central and peripheral nervous system. MOR activation inhibits adenylyl cyclase, opens inwardly rectifying potassium channels, and closes voltage-gated calcium channels, reducing neuronal excitability and neurotransmitter release. Produces analgesia, euphoria, respiratory depression, and decreased gastrointestinal motility.":
    "中枢および末梢神経系に広く分布するGタンパク質共役受容体である、μオピオイド受容体（MOR）に完全作動薬として作用します。MORの活性化は、アデニル酸シクラーゼを阻害し、内向き整流性カリウムチャネルを開き、電位依存性カルシウムチャネルを閉じることで、ニューロンの興奮性と神経伝達物質の放出を低下させます。鎮痛、多幸感、呼吸抑制、消化管運動の低下をもたらします。",
    # Zaleplon / ザレプロン
    "Zaleplon's pharmacology resembles that of the benzodiazepines but is more selective: it binds preferentially to the benzodiazepine site on GABAA receptors containing the α1 subunit (formerly called BZ1 or ω1 receptors), which mainly mediate the sedative effects of benzodiazepines.\n\nUnlike zolpidem, zaleplon also has considerable affinity for the benzodiazepine site on some GABAA receptors containing α2 and α3 subunits, which are associated with the anxiolytic and muscle-relaxant effects of benzodiazepines. Zaleplon is more selective at these sites than lorazepam or zopiclone.\n\nZaleplon increases EEG power density in the δ band and decreases energy in the θ band. Unlike non-selective benzodiazepines and zopiclone, it does not increase power in the β band.\n\nThe pharmacology behind the bizarre hallucinations this compound can cause is unclear and appears not to have been studied directly.":
    "ザレプロンの薬理はベンゾジアゼピン系に似ていますが、より選択的です。α1サブユニットを含むGABAA受容体（以前はBZ1受容体またはω1受容体と呼ばれていました）のベンゾジアゼピン結合部位に優先的に結合します。この受容体は、主にベンゾジアゼピン系の鎮静作用を担っています。\n\nゾルピデムとは異なり、ザレプロンは、α2およびα3サブユニットを含む一部のGABAA受容体のベンゾジアゼピン結合部位にもかなりの親和性を示します。これらの受容体は、ベンゾジアゼピン系の抗不安作用と筋弛緩作用に関連しています。ザレプロンは、これらの部位でロラゼパムやゾピクロンよりも選択的です。\n\nザレプロンは脳波のδ帯域のパワー密度を増加させ、θ帯域のエネルギーを減少させます。非選択的なベンゾジアゼピン系やゾピクロンとは異なり、β帯域のパワーは増加させません。\n\nこの化合物が引き起こすことのある奇妙な幻覚の薬理学的な背景は不明で、直接研究されたことはないようです。",
    # Phenelzine / フェネルジン、Tranylcypromine / トラニルシプロミン、Isocarboxazid / イソカルボキサジド
    "Irreversible Monoamine Oxidase Inhibitor (MAOI)":
    "不可逆的モノアミン酸化酵素阻害薬（MAOI）",
    # Phenelzine / フェネルジン、Tranylcypromine / トラニルシプロミン、Isocarboxazid / イソカルボキサジド
    "Irreversibly inhibits monoamine oxidase enzymes (MAO-A and MAO-B), which are responsible for the oxidative deamination of monoamine neurotransmitters. MAO-A primarily metabolizes serotonin, norepinephrine, and dopamine; MAO-B primarily metabolizes phenylethylamine and dopamine. Inhibition increases synaptic levels of all monoamines. Requires dietary tyramine restriction due to risk of hypertensive crisis.":
    "モノアミン神経伝達物質の酸化的脱アミノ化を担うモノアミン酸化酵素（MAO-AおよびMAO-B）を不可逆的に阻害します。MAO-Aは主にセロトニン、ノルアドレナリン、ドパミンを代謝し、MAO-Bは主にフェネチルアミンとドパミンを代謝します。阻害により、すべてのモノアミンのシナプス内濃度が上昇します。高血圧クリーゼのリスクがあるため、食事中のチラミンを制限する必要があります。",
    # Moclobemide / モクロベミド
    "Reversible Inhibitor of Monoamine Oxidase A (RIMA)":
    "可逆的モノアミン酸化酵素A阻害薬（RIMA）",
    # Moclobemide / モクロベミド
    "Selectively and reversibly inhibits MAO-A, increasing synaptic serotonin and norepinephrine. Unlike irreversible MAOIs, the reversible binding allows dietary tyramine to compete for the enzyme, significantly reducing the risk of hypertensive crisis and eliminating the need for strict dietary restrictions.":
    "MAO-Aを選択的かつ可逆的に阻害し、シナプス内のセロトニンとノルアドレナリンを増加させます。不可逆的なMAOIとは異なり、結合が可逆的であるため、食事由来のチラミンが酵素をめぐって競合できます。これにより、高血圧クリーゼのリスクが大幅に低下し、厳格な食事制限が不要になります。",
    # GW-501516
    "Peroxisome proliferator-activated receptor delta (PPARδ/PPARβ) agonist; does not bind the androgen receptor. Upregulates genes for fatty acid oxidation and mitochondrial biogenesis. Human PK is sparse. GSK discontinued development in 2007 due to multi-organ carcinogenicity in 2-year rodent studies at human-equivalent doses. WADA issued a specific safety warning.":
    "ペルオキシソーム増殖因子活性化受容体δ（PPARδ／PPARβ）作動薬で、アンドロゲン受容体には結合しません。脂肪酸酸化とミトコンドリア生合成に関わる遺伝子の発現を増加させます。ヒトでの薬物動態データはわずかです。ヒト相当用量で行われた2年間のげっ歯類試験で多臓器に発がん性が認められたため、GSKは2007年に開発を中止しました。WADAは個別の安全性警告を出しています。",
    # Remifentanil / レミフェンタニル
    "Mu-opioid receptor agonist rapidly hydrolyzed by nonspecific blood and tissue esterases.":
    "μオピオイド受容体作動薬で、血液および組織の非特異的エステラーゼによって速やかに加水分解されます。",
    # Progesterone Oral Contraceptive - Drospirenone、Progesterone Oral Contraceptive - Norethindrone
    "A progestin that blocks ovulation, thickens cervical mucus, and thins the uterine lining.":
    "排卵を抑え、子宮頸管粘液の粘度を高め、子宮内膜を薄くするプロゲスチンです。",
    # Rimegepant、Ubrogepant、Erenumab
    "Blocks the CGRP receptor, stopping CGRP from binding and activating it.":
    "CGRP受容体を遮断し、CGRPが受容体に結合して活性化するのを防ぎます。",
    # Anastrozole / アナストロゾール
    "Selective non-steroidal aromatase inhibitor, lowering conversion of adrenal androgens to estrone and estradiol.":
    "選択的な非ステロイド性アロマターゼ阻害薬で、副腎アンドロゲンからエストロンおよびエストラジオールへの変換を減少させます。",
    # Evolocumab / エボロクマブ
    "Monoclonal IgG2 that binds PCSK9 and blocks PCSK9-mediated degradation of the LDL receptor.":
    "PCSK9に結合し、PCSK9を介したLDL受容体の分解を阻害するIgG2モノクローナル抗体です。",
    # Vardenafil、Avanafil
    "Inhibits phosphodiesterase type 5, increasing cGMP to relax smooth muscle and increase blood flow to the penis.":
    "ホスホジエステラーゼ5型を阻害し、cGMPを増加させて平滑筋を弛緩させ、陰茎への血流を増やします。",
    # Tesofensine
    "SNDRI; inhibits DAT, NET, and SERT → appetite suppression via hypothalamic circuits. Possible GLP-1 pathway potentiation. Active metabolite M1 via CYP3A4. t½ ~9 days (220 h): extremely long, requires weeks to reach steady state; dose titration essential. Approved in Mexico as Tesomet (tesofensine + metoprolol 25 mg to offset HR increase). WADA S6 in-competition.":
    "セロトニン・ノルアドレナリン・ドパミン再取り込み阻害薬（SNDRI）です。DAT、NET、SERTを阻害し、視床下部の回路を介して食欲を抑制します。GLP-1経路を増強する可能性があります。CYP3A4により活性代謝物M1を生じます。半減期は約9日（220時間）と極めて長く、定常状態に達するまでに数週間を要するため、用量の漸増が不可欠です。メキシコではTesomet（テソフェンシン＋心拍数の増加を相殺するためのメトプロロール25 mg）として承認されています。WADAの分類はS6（競技会時禁止）です。",
    # Carbidopa-Levodopa
    "Levodopa is converted to dopamine in the brain, replacing dopamine lost in Parkinson's disease, while carbidopa blocks its breakdown outside the brain.":
    "レボドパは脳内でドパミンに変換され、パーキンソン病で失われたドパミンを補います。一方、カルビドパは脳の外でのレボドパの分解を阻害します。",
    # Methylcellulose / メチルセルロース
    "Absorbs water in the intestine as a fiber, softening and bulking the stool.":
    "食物繊維として腸内で水分を吸収し、便を軟らかくしてかさを増やします。",
    # Exenatide / エキセナチド
    "Incretins, such as glucagon-like peptide-1 (GLP-1), enhance glucose-dependent insulin secretion and exhibit other antihyperglycemic actions following their release into the circulation from the gut. Bydureon is a GLP-1 receptor agonist that enhances glucose-dependent insulin secretion by the pancreatic beta-cell, suppresses inappropriately elevated glucagon secretion, and slows gastric emptying. The amino acid sequence of exenatide partially overlaps that of human GLP-1. Exenatide is a GLP-1 receptor agonist that has been shown to bind and activate the human GLP-1 receptor in vitro. This leads to an increase in both glucose-dependent synthesis of insulin and in vivo secretion of insulin from pancreatic beta cells, by mechanisms involving cyclic AMP and/or other intracellular signaling pathways. Exenatide promotes insulin release from pancreatic beta-cells in the presence of elevated glucose concentrations.":
    "グルカゴン様ペプチド-1（GLP-1）などのインクレチンは、腸から循環血中に放出された後、グルコース依存性のインスリン分泌を増強し、その他の血糖降下作用も示します。BydureonはGLP-1受容体作動薬で、膵β細胞によるグルコース依存性のインスリン分泌を増強し、不適切に上昇したグルカゴン分泌を抑制し、胃排出を遅らせます。エキセナチドのアミノ酸配列は、ヒトGLP-1の配列と部分的に重なります。エキセナチドは、in vitroでヒトGLP-1受容体に結合して活性化することが示されているGLP-1受容体作動薬です。これにより、環状AMPやその他の細胞内シグナル伝達経路が関わる機序を介して、膵β細胞でのグルコース依存性のインスリン合成と、in vivoでのインスリン分泌の両方が増加します。エキセナチドは、グルコース濃度が上昇しているときに、膵β細胞からのインスリン放出を促進します。",
    # Sugammadex
    "Modified gamma cyclodextrin that complexes rocuronium and vecuronium, lowering the amount free to bind nicotinic cholinergic receptors.":
    "ロクロニウムおよびベクロニウムと複合体を形成する修飾γ-シクロデキストリンで、ニコチン性コリン受容体に結合できる遊離型の量を減少させます。",
    # Ribavirin / リバビリン
    "May act as an analog of the cellular metabolites guanosine and xanthosine.":
    "細胞内代謝物であるグアノシンおよびキサントシンの類似体として作用する可能性があります。",
    # Dantrolene / ダントロレン
    "Blocks ryanodine receptors on the sarcoplasmic reticulum, reducing calcium release and muscle contraction.":
    "筋小胞体のリアノジン受容体を遮断し、カルシウムの放出と筋収縮を減少させます。",
    # Huperzine A / フペルジンA
    "Huperzine A is a reversible acetylcholinesterase inhibitor and an NMDA receptor antagonist.":
    "フペルジンAは、可逆的なアセチルコリンエステラーゼ阻害薬であり、NMDA受容体拮抗薬でもあります。",
    # Primidone / プリミドン
    "Is partly converted to phenobarbital, which prolongs the opening of GABA-A receptor chloride channels.":
    "一部がフェノバルビタールに変換され、これがGABA-A受容体の塩化物チャネルの開口時間を延長します。",
    # Irbesartan / イルベサルタン
    "Angiotensin II is a potent vasoconstrictor formed from angiotensin I in a reaction catalyzed by angiotensin-converting enzyme (ACE, kininase II). Angiotensin II is the principal pressor agent of the renin-angiotensin system (RAS) and also stimulates aldosterone synthesis and secretion by adrenal cortex, cardiac contraction, renal resorption of sodium, activity of the sympathetic nervous system, and smooth muscle cell growth. Irbesartan blocks the vasoconstrictor and aldosterone-secreting effects of angiotensin II by selectively binding to the AT 1 angiotensin II receptor. There is also an AT 2 receptor in many tissues, but it is not involved in cardiovascular homeostasis. Irbesartan is a specific competitive antagonist of AT 1 receptors with a much greater affinity (more than 8500-fold) for the AT 1 receptor than for the AT 2 receptor and no agonist activity.":
    "アンジオテンシンIIは、アンジオテンシン変換酵素（ACE、キニナーゼII）が触媒する反応によってアンジオテンシンIから生成される、強力な血管収縮物質です。レニン・アンジオテンシン系（RAS）の主要な昇圧物質であり、副腎皮質でのアルドステロンの合成と分泌、心収縮、腎臓でのナトリウム再吸収、交感神経系の活動、平滑筋細胞の増殖も刺激します。イルベサルタンは、AT1アンジオテンシンII受容体に選択的に結合することで、アンジオテンシンIIの血管収縮作用とアルドステロン分泌作用を遮断します。AT2受容体も多くの組織に存在しますが、心血管系の恒常性には関与していません。イルベサルタンはAT1受容体の特異的な競合的拮抗薬で、AT2受容体よりもAT1受容体に対してはるかに高い親和性（8,500倍超）を持ち、作動薬としての活性はありません。",
    # Delta-8-THC
    "Cannabinoid CB1 Partial Agonist (Lower Potency)":
    "カンナビノイドCB1受容体部分作動薬（低力価）",
    # Delta-8-THC
    "A positional isomer of Δ9-THC with the ring double bond at the 8-carbon rather than the 9-carbon position. Acts as a CB1 partial agonist with lower binding affinity than Δ9-THC, producing qualitatively similar but generally milder psychoactive effects (euphoria, relaxation, altered perception). Also a weak CB2 partial agonist.":
    "Δ9-THCの位置異性体で、環の二重結合が9位ではなく8位の炭素にあります。CB1受容体の部分作動薬として作用しますが、結合親和性はΔ9-THCより低く、質的には似ているものの全般により穏やかな精神作用（多幸感、リラックス感、知覚の変化）をもたらします。CB2受容体の弱い部分作動薬でもあります。",
    # Methoxetamine / メトキセタミン、3-MeO-PCP、3-HO-PCP、Diphenidine / ジフェニジン ほか2件
    "NMDA Receptor Antagonist (Dissociative)":
    "NMDA受容体拮抗薬（解離性物質）",
    # Methoxetamine / メトキセタミン、3-MeO-PCP、3-HO-PCP、Diphenidine / ジフェニジン ほか2件
    "Blocks N-methyl-D-aspartate (NMDA) glutamate receptors, typically by binding within the ion channel pore as a non-competitive antagonist. NMDA receptor blockade reduces excitatory glutamatergic neurotransmission, producing dissociative anesthesia, analgesia, and altered states of consciousness characterized by feelings of detachment from body and environment.":
    "N-メチル-D-アスパラギン酸（NMDA）型グルタミン酸受容体を遮断します。通常は、イオンチャネルの孔内に結合する非競合的拮抗薬として作用します。NMDA受容体の遮断は興奮性のグルタミン酸作動性神経伝達を低下させ、解離性麻酔、鎮痛、そして身体や周囲の環境から切り離されたような感覚を特徴とする意識状態の変化をもたらします。",
    # Noopept / オムベラセタム
    "Neuropeptide-Derived Cognitive Enhancer":
    "神経ペプチド由来の認知機能増強薬",
    # Noopept / オムベラセタム
    "A dipeptide nootropic structurally related to the racetams but with distinct pharmacology. Acts largely as a prodrug to the endogenous dipeptide cycloprolylglycine, a positive allosteric modulator of AMPA receptors; this potentiation of fast glutamatergic transmission is associated with enhanced long-term potentiation (LTP) and synaptic plasticity. NMDA-receptor involvement is reported but weaker. Downstream, chronic exposure increases expression of brain-derived neurotrophic factor (BDNF) and nerve growth factor (NGF) mRNA in the hippocampus. Active at much lower doses than piracetam.":
    "ジペプチド系のヌートロピックで、構造的にはラセタム系に関連しますが、薬理は異なります。主に、AMPA受容体の陽性アロステリック調節薬である内因性ジペプチド、シクロプロリルグリシンのプロドラッグとして作用します。速いグルタミン酸作動性伝達が増強されることは、長期増強（LTP）とシナプス可塑性の亢進に関連しています。NMDA受容体の関与も報告されていますが、より弱いものです。その下流では、長期的な曝露により、海馬で脳由来神経栄養因子（BDNF）と神経成長因子（NGF）のmRNA発現が増加します。ピラセタムよりもはるかに低い用量で活性を示します。",
    # Tilidine / 2α-(ジメチルアミノ)-1-フェニル-3-シクロヘキセン-1β-カルボン酸エチル
    "Tilidine itself is only a weak μ-opioid receptor agonist. Its pharmacological activity following administration is mediated by its primary active metabolite nortilidine, which is further metabolized to the equally active bisnortilidine. Tilidine is therefore a prodrug. The N-demethylation of tilidine to nortilidine and bisnortilidine occurs in the liver and is catalyzed by the cytochrome P450 enzyme family, primarily CYP3A4, CYP2D6, and CYP2C19.":
    "チリジン自体は、μオピオイド受容体の弱い作動薬にすぎません。使用後の薬理活性は、主要な活性代謝物であるノルチリジンによってもたらされます。ノルチリジンはさらに、同等の活性を持つビスノルチリジンに代謝されます。したがって、チリジンはプロドラッグです。チリジンからノルチリジンおよびビスノルチリジンへのN-脱メチル化は肝臓で起こり、シトクロムP450酵素群、主にCYP3A4、CYP2D6、CYP2C19によって触媒されます。",
    # Acetyl-L-Carnitine / アセチルカルニチン
    "Acetyl Ester of L-Carnitine; Acetyl-Group Carrier":
    "L-カルニチンのアセチルエステル、アセチル基の運搬体",
    # Acetyl-L-Carnitine / アセチルカルニチン
    "Acetyl-L-carnitine is the acetyl ester of L-carnitine and the body's most abundant carnitine ester. Mitochondrial carnitine acetyltransferase makes and breaks it, storing acetyl groups that can return to CoA; carnitine itself carries long-chain fatty acids into mitochondria. In the one study to estimate it, little of an oral dose was absorbed: most ended up as carnitine or, after gut bacteria broke it down, as TMAO. In Alzheimer's disease, oral and intravenous dosing raised it in cerebrospinal fluid in step with plasma. Its acetyl group fed acetylcholine synthesis in rat brain preparations and it raised acetylcholine release in rats; its label's neurotrophic effects come from animal work.":
    "アセチルカルニチンはL-カルニチンのアセチルエステルで、体内で最も豊富なカルニチンエステルです。ミトコンドリアのカルニチンアセチルトランスフェラーゼがその合成と分解を担い、CoAに戻すことのできるアセチル基を蓄えます。カルニチン自体は、長鎖脂肪酸をミトコンドリア内へ運びます。吸収量を推定した唯一の研究では、経口用量のうち吸収されたのはわずかで、大部分はカルニチンになるか、腸内細菌による分解を経てTMAOになりました。アルツハイマー病では、経口投与と静脈内投与により、血漿中濃度に連動して脳脊髄液中の濃度が上昇しました。ラットの脳標本では、そのアセチル基がアセチルコリンの合成に使われ、ラットではアセチルコリンの放出が増加しました。添付文書に記載されている神経栄養作用は、動物での研究に基づくものです。",
    # Doxazosin / ドキサゾシン、Terazosin / テラゾシン
    "Blocks alpha-1 adrenergic receptors, relaxing vascular and bladder-neck smooth muscle.":
    "α1アドレナリン受容体を遮断し、血管および膀胱頸部の平滑筋を弛緩させます。",
    # Chlorzoxazone / クロルゾキサゾン
    "Depresses central nervous system activity, inhibiting the multisynaptic reflexes in the spinal cord that cause muscle spasms.":
    "中枢神経系の活動を抑制し、筋痙攣の原因となる脊髄の多シナプス反射を抑えます。",
    # Agmatine / アグマチン
    "Agmatine functions as an NMDA receptor antagonist, an alpha-2 adrenergic receptor antagonist, and an imidazoline receptor agonist.":
    "アグマチンは、NMDA受容体拮抗薬、α2アドレナリン受容体拮抗薬、イミダゾリン受容体作動薬として作用します。",
    # Tenofovir
    "Phosphorylated to tenofovir diphosphate, which inhibits HIV-1 and HBV reverse transcriptase and terminates the DNA chain.":
    "リン酸化されてテノホビル二リン酸になり、これがHIV-1およびHBVの逆転写酵素を阻害し、DNA鎖の伸長を停止させます。",
    # Zolmitriptan / ゾルミトリプタン
    "Activates 5-HT1B, 5-HT1D, and 5-HT1F receptors, narrowing cranial blood vessels and reducing pain signaling.":
    "5-HT1B、5-HT1D、5-HT1F受容体を活性化し、頭蓋血管を収縮させ、痛みの伝達を抑制します。",
    # IGF-1 LR3
    "Modified recombinant IGF-1 (83-aa analog): IGF-1R agonist.":
    "修飾型の遺伝子組換えIGF-1（83アミノ酸の類似体）で、IGF-1R作動薬です。",
    # IGF-1 LR3
    "Human IGF-1 with an Arg3→Glu substitution and a 13-residue N-terminal extension that sharply reduce IGF-binding-protein affinity, increasing potency and duration. Agonism of IGF-1R drives anabolic hyperplasia/hypertrophy; hypoglycemia is a key risk.":
    "ヒトIGF-1に、Arg3→Glu置換と13残基のN末端延長を加えたものです。これらによりIGF結合タンパク質への親和性が大きく低下し、効力と持続時間が増加します。IGF-1Rへの作動作用が同化的な過形成／肥大を促します。低血糖が主要なリスクです。",
    # Olopatadine / オロパタジン
    "Blocks histamine H1 receptors.":
    "ヒスタミンH1受容体を遮断します。",
    # Olopatadine / オロパタジン
    "Olopatadine is a mast cell stabilizer and a histamine H 1 antagonist. Decreased chemotaxis and inhibition of eosinophil activation has also been demonstrated.":
    "オロパタジンは、肥満細胞安定化薬であり、ヒスタミンH1受容体拮抗薬です。好酸球の走化性の低下と活性化の抑制も示されています。",
    # Quinidine / キニジン
    "Depresses the rapid inward sodium current in cardiac muscle and Purkinje fibers, slowing conduction and reducing automaticity.":
    "心筋およびプルキンエ線維の速い内向きナトリウム電流を抑制し、伝導を遅らせ、自動能を低下させます。",
    # RAD-140
    "Potent oral androgen receptor full agonist with tissue selectivity.":
    "組織選択性を持つ、強力な経口アンドロゲン受容体完全作動薬です。",
    # RAD-140
    "Nonsteroidal SARM; high AR binding affinity, tissue-selective for muscle and bone over prostate; does not bind ERα/ERβ/PR/GR significantly; no aromatization. Long half-life leads to accumulation on daily dosing.":
    "非ステロイド性SARMです。アンドロゲン受容体（AR）への結合親和性が高く、前立腺よりも筋肉と骨に対して組織選択性を示します。ERα／ERβ／PR／GRには顕著に結合せず、芳香化も受けません。半減期が長いため、毎日使用すると蓄積します。",
    # Irinotecan / イリノテカン
    "Irinotecan and its metabolite SN-38 bind the topoisomerase I-DNA complex, blocking religation of single-strand breaks.":
    "イリノテカンとその代謝物SN-38は、トポイソメラーゼI-DNA複合体に結合し、一本鎖切断の再結合を阻害します。",
    # Zoledronic acid
    "Bisphosphonate binding mineralized bone and inhibiting the osteoclast enzyme farnesyl pyrophosphate synthase.":
    "石灰化した骨に結合し、破骨細胞の酵素であるファルネシルピロリン酸合成酵素を阻害するビスホスホネート製剤です。",
    # Desipramine
    "Blocks the noradrenaline transporter, and to a lesser degree the serotonin transporter.":
    "ノルアドレナリントランスポーターを阻害し、セロトニントランスポーターもより弱い程度に阻害します。",
    # Desipramine
    "Available evidence suggests that many depressions have a biochemical basis in the form of a relative deficiency of neurotransmitters such as norepinephrine and serotonin. Norepinephrine deficiency may be associated with relatively low urinary 3-methoxy-4-hydroxyphenyl glycol (MHPG) levels, while serotonin deficiencies may be associated with low spinal fluid levels of 5-hydroxyindoleacetic acid. While the precise mechanism of action of the tricyclic antidepressants is unknown, a leading theory suggests that they restore normal levels of neurotransmitters by blocking the re-uptake of these substances from the synapse in the central nervous system. Evidence indicates that the secondary amine tricyclic antidepressants, including desipramine, may have greater activity in blocking the re-uptake of norepinephrine. Tertiary amine tricyclic antidepressants, such as amitriptyline, may have greater effect on serotonin re-uptake.":
    "現在得られている証拠は、多くのうつ病に、ノルアドレナリンやセロトニンなどの神経伝達物質の相対的な欠乏という生化学的な基盤があることを示唆しています。ノルアドレナリンの欠乏は、尿中の3-メトキシ-4-ヒドロキシフェニルグリコール（MHPG）濃度が比較的低いことに関連している可能性があり、セロトニンの欠乏は、髄液中の5-ヒドロキシインドール酢酸濃度が低いことに関連している可能性があります。三環系抗うつ薬の正確な作用機序は不明ですが、有力な説では、中枢神経系のシナプスからのこれらの物質の再取り込みを阻害することで、神経伝達物質の濃度を正常に戻すと示唆されています。デシプラミンを含む第二級アミンの三環系抗うつ薬は、ノルアドレナリンの再取り込みを阻害する作用がより強い可能性があることが示されています。アミトリプチリンなどの第三級アミンの三環系抗うつ薬は、セロトニンの再取り込みに対する作用がより強い可能性があります。",
    # YK-11
    "Steroidal SARM with dual mechanism: partial AR agonism plus functional myostatin inhibition via follistatin upregulation.":
    "二重の機序を持つステロイド性SARMで、アンドロゲン受容体（AR）への部分作動作用に加え、フォリスタチンの発現増加を介した機能的なミオスタチン阻害作用を示します。",
    # YK-11
    "5α-DHT C17-methyl ester derivative; partial AR agonist (does not induce full N/C-terminal AR interaction unlike DHT) plus functional myostatin inhibitor via follistatin (FST) upregulation, the only characterized SARM with this dual mechanism. FST induction more potent than DHT in C2C12 myoblasts. CAS discrepancy: 1370003-76-1 confirmed by PubChem CID 119058028; 431579-34-9 is an unverified alternate.":
    "5α-DHTのC17-メチルエステル誘導体です。アンドロゲン受容体（AR）の部分作動薬（DHTとは異なり、ARのN末端とC末端の完全な相互作用を誘導しない）であると同時に、フォリスタチン（FST）の発現増加を介した機能的なミオスタチン阻害薬でもあります。特性が調べられたSARMの中で、この二重の機序を持つ唯一のものです。C2C12筋芽細胞でのFST誘導はDHTよりも強力です。CAS番号には不一致があり、1370003-76-1はPubChem CID 119058028で確認されていますが、431579-34-9は未検証の別番号です。",
    # Estrogens, Conjugated / 結合型エストロゲン
    "Estrogens bind nuclear estrogen receptors in estrogen-responsive tissues.":
    "エストロゲンは、エストロゲン応答性組織の核内エストロゲン受容体に結合します。",
    # Alfuzosin
    "Blocks post-synaptic alpha-1 adrenergic receptors in the prostate and bladder neck, relaxing smooth muscle.":
    "前立腺および膀胱頸部のシナプス後α1アドレナリン受容体を遮断し、平滑筋を弛緩させます。",
    # Amiloride / アミロライド、Triamterene / トリアムテレン
    "Blocks epithelial sodium channels in the kidney's collecting duct, reducing sodium reabsorption and potassium loss.":
    "腎臓の集合管にある上皮性ナトリウムチャネルを遮断し、ナトリウムの再吸収とカリウムの喪失を減少させます。",
    # Cathine / カチン
    "Cathine is (1S,2S)-2-amino-1-phenylpropan-1-ol: cathinone with the ketone reduced to an alcohol. That reduction costs most of the potency. Releasing activity is retained but roughly 7–10× weaker, and skewed toward noradrenaline over dopamine, giving a peripheral sympathomimetic and anorectic profile rather than a euphoriant one. Its much longer half-life is why khat's tail outlasts its peak.":
    "カチンは(1S,2S)-2-アミノ-1-フェニルプロパン-1-オールで、カチノンのケトンがアルコールに還元されたものです。この還元により、効力の大部分が失われます。放出作用は残っていますが、およそ7〜10分の1に弱まり、ドパミンよりもノルアドレナリンに偏っているため、多幸感をもたらすというより、末梢の交感神経刺激作用と食欲抑制作用を示します。半減期がはるかに長いことが、チャットの作用がピークを過ぎた後も長く尾を引く理由です。",
    # 6-APB、5-APB
    "Benzofuran Empathogen (Monoamine Releasing Agent)":
    "ベンゾフラン系エンパソーゲン（モノアミン放出薬）",
    # 6-APB
    "A benzofuran analogue of MDA that acts as a serotonin-predominant monoamine releasing agent, releasing serotonin, dopamine, and norepinephrine. Also a potent agonist at 5-HT2B receptors, raising cardiovascular (valvulopathy) safety concerns with repeated use. Produces empathogenic effects similar to MDMA with a longer duration of action.":
    "MDAのベンゾフラン類似体で、セロトニン優位のモノアミン放出薬として作用し、セロトニン、ドパミン、ノルアドレナリンを放出させます。5-HT2B受容体の強力な作動薬でもあり、反復使用に伴う心血管系（弁膜症）の安全性への懸念があります。MDMAに似た共感作用をもたらし、持続時間はより長いです。",
    # RU58841
    "Topical nonsteroidal competitive AR antagonist; designed for scalp application with minimal systemic exposure.":
    "外用の非ステロイド性競合的アンドロゲン受容体（AR）拮抗薬です。全身への曝露を最小限に抑えて頭皮に塗布するよう設計されています。",
    # RU58841
    "Competitive androgen receptor antagonist targeting scalp follicle ARs to block DHT-mediated miniaturization in androgenetic alopecia. Designed for minimal systemic absorption and rapid systemic clearance when absorbed, to reduce systemic antiandrogen effects. Development abandoned; no completed randomized controlled trials.":
    "頭皮の毛包にあるアンドロゲン受容体（AR）を標的とする競合的拮抗薬で、男性型脱毛症におけるDHTを介した毛包の矮小化を阻害します。全身性の抗アンドロゲン作用を減らすため、全身への吸収が最小限で、吸収された場合も速やかに全身から消失するよう設計されています。開発は中止されており、完了したランダム化比較試験はありません。",
    # SS-31
    "Mitochondria-targeting tetrapeptide; binds cardiolipin to stabilize cristae.":
    "ミトコンドリアを標的とするテトラペプチドです。カルジオリピンに結合し、クリステを安定化させます。",
    # SS-31
    "Cell-permeable tetrapeptide that concentrates on the inner mitochondrial membrane and binds cardiolipin, stabilizing cristae architecture, improving electron-transport efficiency, increasing ATP synthesis and reducing reactive oxygen species.":
    "細胞透過性のテトラペプチドで、ミトコンドリア内膜に集積してカルジオリピンに結合し、クリステの構造を安定化させ、電子伝達の効率を改善し、ATP合成を増加させ、活性酸素種を減少させます。",
    # Zafirlukast / ザフィルルカスト
    "Blocks leukotriene CysLT1 receptors, reducing airway inflammation and smooth muscle contraction.":
    "ロイコトリエンCysLT1受容体を遮断し、気道の炎症と平滑筋の収縮を抑制します。",
    # Everolimus / エベロリムス
    "Binds FKBP-12 to form a complex that inhibits mTOR, blocking p70S6K phosphorylation and cell proliferation.":
    "FKBP-12に結合して複合体を形成し、この複合体がmTORを阻害して、p70S6Kのリン酸化と細胞増殖を妨げます。",
    # Liothyronine / トリヨードサイロニン
    "Activates nuclear thyroid hormone receptors, changing the gene transcription that sets metabolic rate.":
    "核内甲状腺ホルモン受容体を活性化し、代謝率を決める遺伝子転写を変化させます。",
    # Alpha-GPC
    "Cholinergic Precursor":
    "コリン作動性前駆体",
    # Alpha-GPC
    "A choline-containing phospholipid and acetylcholine precursor. Crosses the blood-brain barrier and supplies free choline for central acetylcholine synthesis, and glycerophosphate for membrane phospholipid synthesis. Supports cholinergic neurotransmission, which is involved in memory formation, attention, and learning.":
    "コリンを含むリン脂質で、アセチルコリンの前駆体です。血液脳関門を通過し、中枢でのアセチルコリン合成に使われる遊離コリンと、膜リン脂質の合成に使われるグリセロリン酸を供給します。記憶の形成、注意、学習に関わるコリン作動性神経伝達を支えます。",
    # Cromolyn / クロモグリク酸
    "Stabilizes mast cells by blocking calcium influx, reducing release of histamine and other inflammatory mediators.":
    "カルシウムの流入を遮断して肥満細胞を安定化させ、ヒスタミンやその他の炎症性メディエーターの放出を減少させます。",
    # Asenapine
    "Blocks dopamine D2 and serotonin 5-HT2A receptors, with additional activity at other dopamine, serotonin, histamine, and alpha-adrenergic receptors.":
    "ドパミンD2受容体とセロトニン5-HT2A受容体を遮断し、その他のドパミン、セロトニン、ヒスタミン、αアドレナリン受容体にも作用します。",
    # Alendronate / アレンドロン酸、Ibandronate / イバンドロン酸、Risedronate
    "Binds bone hydroxyapatite and inhibits osteoclast activity, reducing bone breakdown.":
    "骨のヒドロキシアパタイトに結合して破骨細胞の活性を阻害し、骨の分解を減少させます。",
    # Gaboxadol / ガボクサドール
    "Gaboxadol acts on the GABA system, but in a different way from benzodiazepines and other GABAergic depressants. Lundbeck has stated that gaboxadol also increases deep (stage 4) sleep.":
    "ガボクサドールはGABA系に作用しますが、その様式はベンゾジアゼピン系や他のGABA作動性の中枢神経抑制薬とは異なります。ルンドベック社は、ガボクサドールが深い睡眠（ステージ4）も増加させると述べています。",
    # CagriSema
    "Co-formulation: long-acting amylin analog (cagrilintide) + GLP-1 receptor agonist (semaglutide).":
    "長時間作用型アミリンアナログ（カグリリンチド）とGLP-1受容体作動薬（セマグルチド）の配合剤です。",
    # CagriSema
    "Fixed-ratio combination of the amylin/calcitonin-receptor agonist cagrilintide and the GLP-1R agonist semaglutide, combining complementary satiety pathways for enhanced weight loss. Under Phase 3 evaluation (REDEFINE program).":
    "アミリン／カルシトニン受容体作動薬カグリリンチドと、GLP-1R作動薬セマグルチドを固定比率で配合したもので、相補的な満腹経路を組み合わせることで体重減少を強化します。第3相試験で評価中です（REDEFINEプログラム）。",
    # AOD-9604
    "Modified C-terminal HGH fragment: lipolytic, no growth effect.":
    "HGHのC末端断片を修飾したもので、脂肪分解作用を持ち、成長作用はありません。",
    # Pancrelipase/Pancrelipase/Pancrelipase
    "Pancreatic lipases, proteases and amylases hydrolyzing fats, protein and starch in the duodenum and proximal small intestine.":
    "十二指腸と小腸近位部で脂肪、タンパク質、デンプンを加水分解する、膵臓由来のリパーゼ、プロテアーゼ、アミラーゼです。",
    # Fenoprofen / フェノプロフェン、Sulindac / スリンダク
    "Reversibly inhibits COX-1 and COX-2 enzymes, reducing prostaglandin production and associated pain and inflammation.":
    "COX-1およびCOX-2酵素を可逆的に阻害し、プロスタグランジンの産生と、それに伴う痛みや炎症を軽減します。",
    # Benazepril
    "Inhibits the angiotensin-converting enzyme, reducing formation of the vasoconstrictor angiotensin II.":
    "アンジオテンシン変換酵素を阻害し、血管収縮物質アンジオテンシンIIの生成を減少させます。",
    # Benazepril
    "Benazepril and benazeprilat inhibit angiotensin-converting enzyme (ACE) in human subjects and animals. Benazeprilat has much greater ACE inhibitory activity than does benazepril. ACE is a peptidyl dipeptidase that catalyzes the conversion of angiotensin I to the vasoconstrictor substance, angiotensin II. Angiotensin II also stimulates aldosterone secretion by the adrenal cortex. Inhibition of ACE results in decreased plasma angiotensin II, which leads to decreased vasopressor activity and to decreased aldosterone secretion. The latter decrease may result in a small increase of serum potassium. Removal of angiotensin II negative feedback on renin secretion leads to increased plasma renin activity. In animal studies, benazepril had no inhibitory effect on the vasopressor response to angiotensin II and did not interfere with the hemodynamic effects of the autonomic neurotransmitters acetylcholine, epinephrine, and norepinephrine.":
    "ベナゼプリルとベナゼプリラートは、ヒトおよび動物でアンジオテンシン変換酵素（ACE）を阻害します。ベナゼプリラートのACE阻害活性は、ベナゼプリルよりもはるかに高いです。ACEはペプチジルジペプチダーゼで、アンジオテンシンIから血管収縮物質アンジオテンシンIIへの変換を触媒します。アンジオテンシンIIは、副腎皮質からのアルドステロン分泌も刺激します。ACEの阻害により血漿中のアンジオテンシンIIが減少し、昇圧活性とアルドステロン分泌が低下します。アルドステロン分泌の低下により、血清カリウムがわずかに上昇することがあります。レニン分泌に対するアンジオテンシンIIの負のフィードバックがなくなると、血漿レニン活性が上昇します。動物試験では、ベナゼプリルはアンジオテンシンIIに対する昇圧反応を阻害せず、自律神経系の神経伝達物質であるアセチルコリン、アドレナリン、ノルアドレナリンの血行動態への作用も妨げませんでした。",
    # HGH Fragment 176-191
    "C-terminal HGH fragment: lipolytic, no growth/IGF effect.":
    "HGHのC末端断片で、脂肪分解作用を持ち、成長作用やIGFへの作用はありません。",
    # HGH Fragment 176-191
    "hGH(176-191), a 15-residue C-terminal fragment of growth hormone (parent of AOD-9604 minus the added Tyr). Promotes lipolysis via a fat-cell β3 pathway without growth or IGF-1 effects.":
    "hGH(176-191)は、成長ホルモンの15残基からなるC末端断片です（AOD-9604から付加されたTyrを除いた親ペプチド）。脂肪細胞のβ3経路を介して脂肪分解を促進し、成長作用やIGF-1への作用は示しません。",
    # Tiotropium-Olodaterol
    "Tiotropium blocks muscarinic receptors and olodaterol activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "チオトロピウムはムスカリン受容体を遮断し、オロダテロールは気道のβ2アドレナリン受容体を活性化して、気道平滑筋を弛緩させます。",
    # Flmodafinil
    "Bisfluoromodafinil is a dopamine reuptake inhibitor. Its affinity for the dopamine transporter is lower than that of modafinil.":
    "ビスフルオロモダフィニルはドパミン再取り込み阻害薬です。ドパミントランスポーターへの親和性は、モダフィニルよりも低いです。",
    # Baloxavir / バロキサビルマルボキシル
    "Inhibits the influenza polymerase acidic endonuclease, blocking viral gene transcription and replication.":
    "インフルエンザウイルスのポリメラーゼ酸性タンパク質のエンドヌクレアーゼを阻害し、ウイルス遺伝子の転写と複製を妨げます。",
    # Salmeterol / サルメテロール、Indacaterol / インダカテロール、Olodaterol / オロダテロール
    "Activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "気道のβ2アドレナリン受容体を活性化し、気道平滑筋を弛緩させます。",
    # Insulin aspart
    "The primary activity of Fiasp is the regulation of glucose metabolism. Insulins, including insulin aspart, the active ingredient in Fiasp, exert their specific action through binding to insulin receptors. Receptor-bound insulin lowers blood glucose by facilitating cellular uptake of glucose into skeletal muscle and adipose tissue and by inhibiting the output of glucose from the liver. Insulin inhibits lipolysis in the adipocyte, inhibits proteolysis, and enhances protein synthesis.":
    "Fiaspの主な作用は、グルコース代謝の調節です。Fiaspの有効成分であるインスリン アスパルトを含むインスリンは、インスリン受容体に結合することで特異的な作用を発揮します。受容体に結合したインスリンは、骨格筋と脂肪組織の細胞へのグルコースの取り込みを促進し、肝臓からのグルコースの放出を抑制することで、血糖値を低下させます。また、脂肪細胞での脂肪分解を抑制するほか、タンパク質分解を抑制し、タンパク質合成を促進します。",
    # Budesonide-Formoterol
    "Budesonide activates glucocorticoid receptors, reducing airway inflammation, and formoterol activates beta-2 adrenergic receptors, relaxing airway smooth muscle.":
    "ブデソニドは糖質コルチコイド受容体を活性化して気道の炎症を抑制し、ホルモテロールはβ2アドレナリン受容体を活性化して気道平滑筋を弛緩させます。",
    # Triptorelin
    "GnRH receptor superagonist (decapeptide, D-Trp6).":
    "GnRH受容体のスーパーアゴニストです（デカペプチド、D-Trp6）。",
    # Triptorelin
    "GnRH agonist decapeptide with a D-Trp6 substitution. Produces an initial LH/FSH flare followed by receptor downregulation and gonadotropin suppression with continuous (depot) dosing.":
    "D-Trp6置換を持つデカペプチドのGnRH作動薬です。持続的な使用（デポ製剤）では、初期にLH／FSHの一過性の急上昇（フレア）が生じ、続いて受容体の発現低下とゴナドトロピンの抑制が起こります。",
    # Epoprostenol / プロスタサイクリン
    "Directly dilates pulmonary and systemic arterial vascular beds and inhibits platelet aggregation.":
    "肺動脈および全身の動脈血管床を直接拡張し、血小板の凝集を阻害します。",
    # Dalbavancin
    "Dalbavancin is an antibacterial drug.":
    "ダルババンシンは抗菌薬です。",
    # Xanomeline / キサノメリン
    "Muscarinic acetylcholine receptor agonist functionally selective for the M1 and M4 subtypes. It is the CNS-active component of Cobenfy, paired with trospium, a peripheral antimuscarinic that blunts cholinergic side effects without entering the brain. The first antipsychotic that works without blocking dopamine D2 receptors.":
    "ムスカリン性アセチルコリン受容体作動薬で、M1およびM4サブタイプに機能的選択性を示します。Cobenfyに含まれる中枢作用成分であり、脳に入らずにコリン作動性の副作用を和らげる末梢性抗ムスカリン薬トロスピウムと組み合わされています。ドパミンD2受容体を遮断せずに作用する、初めての抗精神病薬です。",
    # Xanomeline / キサノメリン
    "Xanomeline binds M1–M5 with comparable affinity (Kᵢ ≈ 10, 12, 17, 7, 22 nM at M1–M5) but drives agonist signaling preferentially at M1 and M4, which is the basis of its antipsychotic effect. It is marketed only as the fixed-dose combination Cobenfy (xanomeline + trospium chloride), approved for schizophrenia in adults; trospium is a quaternary antimuscarinic confined to the periphery, added to curb the nausea and other cholinergic effects xanomeline causes alone. Oral, twice daily: xanomeline Tₘₐₓ ≈ 2 h, t½ ≈ 5 h, cleared mainly by CYP2D6.":
    "キサノメリンはM1〜M5受容体に同程度の親和性で結合します（M1〜M5のKᵢはそれぞれ約10、12、17、7、22 nM）が、作動薬としてのシグナルは主にM1とM4で生じ、これが抗精神病作用の基盤となっています。キサノメリンは、成人の統合失調症に承認された固定用量配合剤Cobenfy（キサノメリン＋トロスピウム塩化物）としてのみ販売されています。トロスピウムは作用が末梢に限られる第四級アンモニウムの抗ムスカリン薬で、キサノメリン単独で生じる悪心やその他のコリン作動性の作用を抑えるために加えられています。1日2回の経口使用で、キサノメリンのTₘₐₓは約2時間、半減期は約5時間であり、主にCYP2D6によって消失します。",
    # Pindolol / ピンドロール
    "Blocks beta-1 and beta-2 adrenergic receptors, reducing heart rate and contraction force.":
    "β1およびβ2アドレナリン受容体を遮断し、心拍数と収縮力を低下させます。",
    # Asparaginase / アスパラギナーゼ
    "Catalyzes deamidation of asparagine to aspartic acid and ammonia, lowering circulating asparagine.":
    "アスパラギンからアスパラギン酸とアンモニアへの脱アミド化を触媒し、血中のアスパラギンを減少させます。",
    # Phentolamine / フェントラミン
    "Produces a short-duration alpha-adrenergic block, relaxing vascular smooth muscle.":
    "短時間のαアドレナリン受容体遮断作用を示し、血管平滑筋を弛緩させます。",
    # Flualprazolam / フルアルプラゾラム
    "Flualprazolam can be described as the 2'-fluoro derivative of alprazolam, or as a fluoro-substituted (rather than chloro-substituted) analogue of triazolam, with similar sedative and anxiolytic properties.":
    "フルアルプラゾラムは、アルプラゾラムの2'-フルオロ誘導体、またはトリアゾラムの塩素置換基をフッ素に置き換えた類似体と説明でき、これらに似た鎮静作用と抗不安作用を持ちます。",
    # Picamilon / ピカミロン
    "Picamilon is able to cross the blood-brain barrier (BBB), an effect attributed primarily to niacin's vasodilatory properties. Once inside the brain, the molecule is hydrolyzed into GABA and niacin.\n\nOnce in the brain, GABA activates GABA receptors (including GABAA and GABAB), potentially producing relaxing and anxiolytic effects, while niacin increases cerebral blood flow through vasodilation. This additional cerebral blood flow is generally considered to account for picamilon's neuroprotective and nootropic benefits. Fresh blood entering the brain delivers new oxygen and enhances the delivery and uptake of glucose and other nutrients, which may improve alertness and overall brain energy.\n\nResearch indicates that the combination of niacin and GABA affects the regulation of neurotransmitters in the brain. One study on Parkinson's disease found that picamilon can normalize levels of serotonin and dopamine in the brain, as well as dopamine uptake.":
    "ピカミロンは血液脳関門（BBB）を通過することができ、この作用は主にナイアシンの血管拡張作用によるものとされています。脳内に入ると、分子はGABAとナイアシンに加水分解されます。\n\n脳内では、GABAがGABA受容体（GABAAおよびGABABを含む）を活性化し、リラックス作用や抗不安作用をもたらす可能性があります。一方、ナイアシンは血管を拡張させて脳血流を増加させます。ピカミロンの神経保護作用とヌートロピック作用は、一般にこの脳血流の増加によるものと考えられています。脳に入る新鮮な血液は新たな酸素を届け、グルコースやその他の栄養素の供給と取り込みを高めるため、覚醒度や脳全体のエネルギーを改善する可能性があります。\n\n研究では、ナイアシンとGABAの組み合わせが脳内の神経伝達物質の調節に影響することが示されています。パーキンソン病に関するある研究では、ピカミロンが脳内のセロトニンとドパミンの濃度、およびドパミンの取り込みを正常化できることが認められました。",
    # Ganciclovir / ガンシクロビル
    "Valganciclovir is an antiviral drug with activity against CMV.":
    "バルガンシクロビルは、CMVに対して活性を示す抗ウイルス薬です。",
    # Ariadne / 4-メチル-2,5-ジメトキシ-α-エチルフェネチルアミン
    "The psychedelic effects of 4C-D are believed to arise from its activity as a partial agonist at 5-HT receptors. How they produce the psychedelic experience is not yet known.\n\nIn a forum discussion, users have proposed that 4C-D may function as a monoamine oxidase inhibitor (MAOI), based on its structural resemblance to 5-MeO-7-Me-AET or 7-Me-AET, the latter of which has been demonstrated to be a potent MAOI and serotonin releasing agent. No evidence supports this property for 4C-D.":
    "4C-Dのサイケデリック作用は、5-HT受容体の部分作動薬としての活性から生じると考えられています。これがどのようにサイケデリック体験をもたらすのかは、まだわかっていません。\n\nフォーラムでの議論では、4C-Dは5-MeO-7-Me-AETや7-Me-AETと構造が似ていることから、モノアミン酸化酵素阻害薬（MAOI）として機能する可能性があるとユーザーが提案しています。後者の7-Me-AETは、強力なMAOIおよびセロトニン放出薬であることが示されています。4C-Dがこの性質を持つことを裏付ける証拠はありません。",
    # Galcanezumab、Fremanezumab
    "Binds and neutralizes the CGRP ligand, blocking it from activating its receptor.":
    "CGRPリガンドに結合して中和し、CGRPが受容体を活性化するのを防ぎます。",
    # Fluticasone-Salmeterol
    "Fluticasone activates glucocorticoid receptors, reducing airway inflammation, and salmeterol activates beta-2 adrenergic receptors, relaxing airway smooth muscle.":
    "フルチカゾンは糖質コルチコイド受容体を活性化して気道の炎症を抑制し、サルメテロールはβ2アドレナリン受容体を活性化して気道平滑筋を弛緩させます。",
    # Acalabrutinib / アカラブルチニブ
    "Covalent inhibitor of Bruton's tyrosine kinase, blocking B-cell antigen receptor and cytokine receptor signaling.":
    "ブルトン型チロシンキナーゼの共有結合型阻害薬で、B細胞抗原受容体とサイトカイン受容体のシグナル伝達を遮断します。",
    # Choline bitartrate / 重酒石酸コリン
    "Choline and its metabolites serve three primary physiological functions:\n\nPhospholipid synthesis. Choline is necessary for the production of various phospholipids, which form cell membranes and signaling lipid rafts. Neural lipid rafts are receiving increasing attention in the field of psychiatry. Cholinergic neurotransmission, as a precursor to acetylcholine synthesis. Choline supplementation may allow acetylcholine to accumulate to higher levels than would otherwise occur. Since acetylcholine is involved in memory function, this may explain the nootropic effects. Production of trimethylamine (betaine). Trimethylamine is necessary for osmoregulation and is also involved in the synthesis of SAM-e.":
    "コリンとその代謝物は、主に3つの生理的機能を担っています。\n\nリン脂質の合成。コリンは、細胞膜やシグナル伝達に関わる脂質ラフトを形成する、さまざまなリン脂質の産生に必要です。神経の脂質ラフトは、精神医学の分野でますます注目を集めています。アセチルコリン合成の前駆体としての、コリン作動性神経伝達。コリンの補給により、アセチルコリンが本来よりも高い濃度まで蓄積できるようになる可能性があります。アセチルコリンは記憶機能に関わっているため、これがヌートロピック作用を説明している可能性があります。トリメチルアミン（ベタイン）の産生。トリメチルアミンは浸透圧調節に必要で、SAM-eの合成にも関わっています。",
    # Ivacaftor / イヴァカフトール
    "Potentiator of the CFTR chloride channel, raising its open probability at the epithelial cell surface.":
    "CFTR塩化物チャネルの増強薬で、上皮細胞表面でのチャネルの開口確率を高めます。",
    # Alirocumab / アリロクマブ
    "Binds PCSK9, blocking it from breaking down LDL receptors and lowering LDL cholesterol levels.":
    "PCSK9に結合してLDL受容体の分解を防ぎ、LDLコレステロール値を低下させます。",
    # Desirudin
    "Direct inhibitor of free and clot-bound thrombin, one molecule binding one thrombin molecule.":
    "遊離型および血栓結合型のトロンビンに対する直接阻害薬で、1分子が1分子のトロンビンに結合します。",
    # Famciclovir / ファムシクロビル
    "Converts to penciclovir, which inhibits viral DNA polymerase, blocking viral DNA replication.":
    "ペンシクロビルに変換され、これがウイルスのDNAポリメラーゼを阻害して、ウイルスDNAの複製を妨げます。",
    # Rotigotine / ロチゴチン
    "Non-ergoline dopamine agonist stimulating dopamine receptors within the caudate-putamen.":
    "尾状核・被殻のドパミン受容体を刺激する、非麦角系のドパミン作動薬です。",
    # 5-APB
    "A benzofuran analogue that releases serotonin, dopamine, and norepinephrine via transporter reversal, and acts as an agonist at 5-HT2B receptors. Produces empathogenic and mildly psychedelic effects with a profile between MDMA and MDA.":
    "ベンゾフラン類似体で、トランスポーターを逆向きに作動させてセロトニン、ドパミン、ノルアドレナリンを放出させ、5-HT2B受容体の作動薬としても作用します。共感作用と軽度のサイケデリック作用をもたらし、その特徴はMDMAとMDAの中間に位置します。",
    # S4
    "Oral androgen receptor partial agonist (Ki ~4 nM); tissue-selective; notable ocular AR binding.":
    "経口アンドロゲン受容体（AR）部分作動薬です（Ki：約4 nM）。組織選択性を示し、眼のARへの結合が目立ちます。",
    # S4
    "Nonsteroidal SARM; AR partial agonist, weaker androgenic activity at prostate vs full agonists. Also binds ocular ARs, causing reversible yellow-tint vision and night-vision impairment at higher doses. Short half-life requires split dosing.":
    "非ステロイド性SARMです。アンドロゲン受容体（AR）の部分作動薬で、完全作動薬と比べて前立腺でのアンドロゲン活性が弱いです。眼のARにも結合し、高用量では視界が黄色みを帯びる可逆的な変化と夜間視力の低下を引き起こします。半減期が短いため、用量を分割して使用する必要があります。",
    # Levalbuterol / レボサルブタモール
    "Rapidly activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "気道のβ2アドレナリン受容体を速やかに活性化し、気道平滑筋を弛緩させます。",
    # Dermorphin / デルモルフィン
    "Highly selective μ-opioid receptor agonist (heptapeptide, D-Ala2).":
    "選択性の高いμオピオイド受容体作動薬です（ヘプタペプチド、D-Ala2）。",
    # Dermorphin / デルモルフィン
    "Naturally occurring heptapeptide containing a D-Ala residue. Highly selective and potent μ-opioid receptor agonist (~30–40× morphine), with poor CNS penetration when given peripherally.":
    "D-Ala残基を含む、天然に存在するヘプタペプチドです。選択性が高く強力なμオピオイド受容体作動薬（モルヒネの約30〜40倍）で、末梢から投与した場合、中枢神経系への移行はわずかです。",
    # Eutylone
    "MDNEB acts simultaneously as a reuptake inhibitor and releasing agent for the neurotransmitters serotonin, norepinephrine, and dopamine. MDNEB modulates these neurotransmitters, which are responsible for pleasure, reward, motivation, and focus. By inhibiting the reuptake and reabsorption of these neurotransmitters following completion of neural impulse transmission, it allows them to accumulate extracellularly and be re-utilized, producing stimulant and euphoric effects.\n\nCompared to MDMC, MDNEB has a substantially lower affinity for the norepinephrine transporter, while its affinity for the serotonin and dopamine transporters is similar. Despite this lower affinity, MDNEB remains a more potent reuptake inhibitor than MDMA, though with lower overall potency and a more balanced catecholaminergic profile. As a substance with both releasing and reuptake-inhibiting properties, it also possesses relatively robust releasing activity.":
    "MDNEBは、神経伝達物質セロトニン、ノルアドレナリン、ドパミンの再取り込み阻害薬と放出薬の両方として同時に作用します。MDNEBは、快感、報酬、意欲、集中を担うこれらの神経伝達物質を調節します。神経インパルスの伝達が終わった後に、これらの神経伝達物質の再取り込みと再吸収を阻害することで、細胞外に蓄積させて再利用できるようにし、刺激作用と多幸感をもたらします。\n\nMDMCと比べて、MDNEBのノルアドレナリントランスポーターへの親和性は大幅に低い一方、セロトニントランスポーターとドパミントランスポーターへの親和性は同程度です。親和性が低いにもかかわらず、MDNEBはMDMAよりも強力な再取り込み阻害薬ですが、全体的な効力は低く、カテコールアミン作動性の特徴はよりバランスがとれています。放出作用と再取り込み阻害作用の両方を持つ物質として、比較的強い放出活性も備えています。",
    # Prolintane
    "Prolintane is believed to act primarily as a mild norepinephrine-dopamine reuptake inhibitor. Reducing the reuptake of norepinephrine and dopamine leads to elevated concentrations of both catecholamine neurotransmitters in the synaptic cleft (the gap between neurons). This reduction in reuptake activity enhances and prolongs dopaminergic and noradrenergic signaling at dopamine and norepinephrine receptors on receiving neurons. This acute increase in neurotransmitter concentrations in the brain is believed to be responsible for the pharmacological effects of prolintane at high doses.\n\nBecause it acts primarily as a catecholamine reuptake inhibitor, prolintane is pharmacologically closer to cocaine or methylphenidate than to amphetamine. By contrast, amphetamine acts primarily as an agonist that indirectly releases dopamine and norepinephrine by activating TAAR1 receptors.":
    "プロリンタンは、主に軽度のノルアドレナリン・ドパミン再取り込み阻害薬として作用すると考えられています。ノルアドレナリンとドパミンの再取り込みが減少すると、シナプス間隙（ニューロンとニューロンの隙間）で両方のカテコールアミン神経伝達物質の濃度が上昇します。この再取り込み活性の低下により、受け手側のニューロンにあるドパミン受容体とノルアドレナリン受容体で、ドパミン作動性およびノルアドレナリン作動性のシグナル伝達が増強され、長く続きます。脳内の神経伝達物質濃度のこの急激な上昇が、高用量でのプロリンタンの薬理作用をもたらすと考えられています。\n\n主にカテコールアミン再取り込み阻害薬として作用するため、プロリンタンは薬理学的にアンフェタミンよりもコカインやメチルフェニデートに近い物質です。これに対してアンフェタミンは、主にTAAR1受容体を活性化してドパミンとノルアドレナリンを間接的に放出させる作動薬として作用します。",
    # Fluocinolone Acetonide / フルオシノロンアセトニド
    "Corticosteroid that induces lipocortins, inhibiting phospholipase A2 and the release of arachidonic acid.":
    "リポコルチンを誘導し、ホスホリパーゼA2とアラキドン酸の放出を阻害するコルチコステロイドです。",
    # Ifosfamide / イホスファミド
    "Prodrug activated by hepatic cytochrome P450 to isophosphoramide mustard, which crosslinks DNA at guanine N-7.":
    "肝臓のシトクロムP450によってイソホスホルアミドマスタードに活性化されるプロドラッグで、これがグアニンのN-7位でDNAを架橋します。",
    # Almotriptan / アルモトリプタン
    "Almotriptan binds with high affinity to 5-HT 1D, 5-HT 1B, and 5-HT 1F receptors. Almotriptan has weak affinity for 5-HT 1A and 5-HT 7 receptors, but has no significant affinity or pharmacological activity at 5-HT 2, 5-HT 3, 5-HT 4, 5-HT 6; alpha or beta adrenergic; adenosine (A 1, A 2 ); angiotensin (AT 1, AT 2 ); dopamine (D 1, D 2 ); endothelin (ET A, ET B ); or tachykinin (NK 1, NK 2, NK 3 ) binding sites.":
    "アルモトリプタンは、5-HT1D、5-HT1B、5-HT1F受容体に高い親和性で結合します。5-HT1Aおよび5-HT7受容体への親和性は弱く、5-HT2、5-HT3、5-HT4、5-HT6、αまたはβアドレナリン、アデノシン（A1、A2）、アンジオテンシン（AT1、AT2）、ドパミン（D1、D2）、エンドセリン（ETA、ETB）、タキキニン（NK1、NK2、NK3）の各結合部位には、顕著な親和性や薬理活性を示しません。",
    # Bemethyl
    "Actoprotector/antihypoxant; activates genomic pathways increasing RNA synthesis and gluconeogenic enzyme induction.":
    "アクトプロテクター／抗低酸素薬です。ゲノム経路を活性化し、RNA合成と糖新生酵素の誘導を増加させます。",
    # Bemethyl
    "Benzimidazole actoprotector; activates PEPCK and G6Pase (gluconeogenic enzymes) via RNA synthesis induction; increases mitochondrial ATP production; antioxidant (reduces lipid peroxidation); antihypoxant (improves cellular oxygen utilization efficiency). BBB-penetrant. Accumulates with repeated doses. Mechanism distinct from classical monoaminergic stimulants. Russian/CIS registered pharmaceutical (Metaprot); not FDA/EMA approved.":
    "ベンズイミダゾール系のアクトプロテクターです。RNA合成の誘導を介してPEPCKとG6Pase（糖新生酵素）を活性化し、ミトコンドリアでのATP産生を増加させます。抗酸化作用（脂質過酸化の減少）と抗低酸素作用（細胞の酸素利用効率の改善）も示します。血液脳関門（BBB）を通過します。反復使用により蓄積します。作用機序は、古典的なモノアミン作動性の刺激薬とは異なります。ロシア／CISで登録されている医薬品（Metaprot）で、FDA／EMAには承認されていません。",
    # S-23
    "High-affinity androgen receptor full agonist (Ki ~1.7 nM); tissue-selective SARM.":
    "高親和性のアンドロゲン受容体完全作動薬です（Ki：約1.7 nM）。組織選択的なSARMです。",
    # Thozalinone / トザリノン
    "NE and DA releaser (amphetamine-like mechanism); milder stimulant profile than amphetamine with minimal serotonergic activity.":
    "ノルアドレナリンとドパミンの放出薬です（アンフェタミン様の機序）。アンフェタミンよりも穏やかな刺激作用を示し、セロトニン作動性の活性はごくわずかです。",
    # Thozalinone / トザリノン
    "Oxazolinone CNS stimulant/antidepressant developed by Lederle Laboratories in the 1960s. Mechanism: norepinephrine and dopamine release (amphetamine-like), minimal serotonergic activity. Clinical antidepressant effect demonstrated in historical trials. Discontinued. DEA controlled substance status indicated by multiple secondary sources (exact schedule unconfirmed in primary DEA sources).":
    "オキサゾリノン系の中枢神経刺激薬／抗うつ薬で、1960年代にレダリー・ラボラトリーズ社によって開発されました。作用機序はノルアドレナリンとドパミンの放出（アンフェタミン様）で、セロトニン作動性の活性はごくわずかです。過去の試験で臨床的な抗うつ効果が示されました。販売は中止されています。複数の二次資料がDEAの規制物質であることを示しています（正確なスケジュールは、DEAの一次資料では確認されていません）。",
    # Bivalirudin
    "Reversibly inhibits thrombin by binding both its catalytic site and its anion-binding exosite.":
    "トロンビンの触媒部位と陰イオン結合エキソサイトの両方に結合し、トロンビンを可逆的に阻害します。",
    # Granisetron / グラニセトロン
    "Selective 5-HT3 receptor antagonist with little affinity for other serotonin, adrenergic, dopamine or histamine receptors.":
    "選択的5-HT3受容体拮抗薬で、他のセロトニン受容体、アドレナリン受容体、ドパミン受容体、ヒスタミン受容体への親和性はほとんどありません。",
    # Pyrazolam / ピラゾラム
    "Benzodiazepines produce their effects by binding to the benzodiazepine receptor site and acting on γ-aminobutyric acid (GABA) receptors, thereby amplifying the efficiency and potency of the neurotransmitter GABA. Because this site is the most prolific inhibitory receptor complex in the brain, its modulation accounts for the sedative (or depressant) effects of pyrazolam on the nervous system.\n\nThe anticonvulsant properties of benzodiazepines may be attributable in part or in full to binding at voltage-dependent sodium channels rather than at benzodiazepine receptors.\n\nPyrazolam is most selective for the α2 and α3 receptor subtypes. It is excreted unchanged and therefore does not interact with hepatic enzymes in the way other benzodiazepines do.\n\nPyrazolam is structurally similar to alprazolam and bromazepam.":
    "ベンゾジアゼピン系は、ベンゾジアゼピン受容体部位に結合してγ-アミノ酪酸（GABA）受容体に作用し、神経伝達物質GABAの効率と効力を増幅することで作用をもたらします。この部位は脳内で最も豊富な抑制性受容体複合体であるため、その調節が、神経系に対するピラゾラムの鎮静（または抑制）作用をもたらします。\n\nベンゾジアゼピン系の抗けいれん作用は、その一部または全部が、ベンゾジアゼピン受容体ではなく電位依存性ナトリウムチャネルへの結合による可能性があります。\n\nピラゾラムは、α2およびα3受容体サブタイプに対して最も高い選択性を示します。未変化体のまま排泄されるため、他のベンゾジアゼピン系のように肝酵素と相互作用することはありません。\n\nピラゾラムは、アルプラゾラムおよびブロマゼパムと構造が似ています。",
    # Bretazenil / ブレタゼニル
    "Non-selective GABA-A BZD-site partial agonist (~35–58% intrinsic activity vs full agonist), with reduced tolerance and dependence potential compared to full agonists.":
    "GABA-A受容体ベンゾジアゼピン（BZD）結合部位の非選択的な部分作動薬で（固有活性は完全作動薬の約35〜58%）、完全作動薬と比べて耐性や依存を生じる可能性が低くなっています。",
    # Bretazenil / ブレタゼニル
    "Imidazo[1,2-a]-pyrrolo[2,3-d]-benzodiazepine; partial agonist at BZD binding site across α1–α6 subunit-containing GABA-A receptors (~35–58% maximal efficacy). Can precipitate withdrawal in BZD-tolerant users by occupying the site without full agonism. Never marketed. Potency: 0.5 mg ≈ 10 mg diazepam (psychomotor impairment studies). t½ ~2–4.5 h across multiple human PK studies.":
    "イミダゾ[1,2-a]-ピロロ[2,3-d]-ベンゾジアゼピンです。α1〜α6サブユニットを含むGABA-A受容体のベンゾジアゼピン（BZD）結合部位に、部分作動薬として作用します（最大効力は約35〜58%）。BZDに耐性のある使用者では、完全な作動作用を示さずに結合部位を占有するため、離脱症状を誘発することがあります。市販されたことはありません。力価は、0.5 mgがジアゼパム10 mgにほぼ相当します（精神運動機能障害の試験）。ヒトでの複数の薬物動態試験で、半減期は約2〜4.5時間でした。",
    # Busulfan / ブスルファン
    "Bifunctional alkylating agent that hydrolyzes to reactive carbonium ions which alkylate DNA.":
    "加水分解されて反応性のカルボニウムイオンを生じ、これがDNAをアルキル化する二官能性アルキル化薬です。",
    # Panitumumab / パニツムマブ
    "The EGFR is a transmembrane glycoprotein that is a member of a subfamily of type I receptor tyrosine kinases, including EGFR, HER2, HER3, and HER4. EGFR is constitutively expressed in normal epithelial tissues, including the skin and hair follicle. EGFR is overexpressed in certain human cancers, including colon and rectum cancers. Interaction of EGFR with its normal ligands (e.g., EGF, transforming growth factor-alpha) leads to phosphorylation and activation of a series of intracellular proteins, which in turn regulate transcription of genes involved with cellular growth and survival, motility, and proliferation. KRAS (Kirsten rat sarcoma 2 viral oncogene homologue) and NRAS (Neuroblastoma RAS viral oncogene homologue) are highly related members of the RAS oncogene family.":
    "EGFRは膜貫通型の糖タンパク質で、EGFR、HER2、HER3、HER4を含むI型受容体チロシンキナーゼのサブファミリーに属します。EGFRは、皮膚や毛包を含む正常な上皮組織で恒常的に発現しています。結腸がんや直腸がんを含む特定のヒトのがんでは、EGFRが過剰発現しています。EGFRが正常なリガンド（EGF、トランスフォーミング増殖因子αなど）と相互作用すると、一連の細胞内タンパク質がリン酸化されて活性化し、細胞の成長と生存、運動性、増殖に関わる遺伝子の転写が調節されます。KRAS（Kirstenラット肉腫2ウイルスがん遺伝子ホモログ）とNRAS（神経芽腫RASウイルスがん遺伝子ホモログ）は、RASがん遺伝子ファミリーの中で互いに非常に近縁なメンバーです。",
    # AC-262536
    "Nonsteroidal AR partial agonist (Ki ~5 nM, ~64% of the maximal DHT response); anabolic:androgenic ratio ~2.45:1 in rat.":
    "非ステロイド性のアンドロゲン受容体（AR）部分作動薬です（Ki：約5 nM、DHTの最大反応の約64%）。ラットでの同化作用とアンドロゲン作用の比は約2.45:1です。",
    # AC-262536
    "Bicyclic azabicyclooctane scaffold SARM; potent AR partial agonist in cell-based assays, selective over other nuclear receptors. Never tested in humans: all data from rat studies. No published PK in any species.":
    "二環式のアザビシクロオクタン骨格を持つSARMです。細胞を用いた試験では強力なアンドロゲン受容体（AR）部分作動薬であり、他の核内受容体に対して選択性を示します。ヒトで試験されたことはなく、すべてのデータはラットの研究によるものです。どの動物種でも薬物動態は公表されていません。",
    # Eptifibatide
    "Reversibly blocks platelet GP IIb/IIIa, keeping fibrinogen and von Willebrand factor from binding.":
    "血小板のGP IIb/IIIaを可逆的に遮断し、フィブリノーゲンとフォン・ヴィレブランド因子の結合を防ぎます。",
    # 4'-DMA-7,8-DHF
    "4'-DMA-7,8-DHF is a synthetic derivative of 7,8-dihydroxyflavone (7,8-DHF), the small-molecule TrkB agonist. A 4'-dimethylamino substituent gives it higher TrkB agonistic activity than the parent and a more robust, longer-lasting TrkB activation in animals, along with greater antiapoptotic activity; chronic oral dosing promotes hippocampal neurogenesis and produces marked antidepressant effects in mice. In the Huntington's-disease mouse model, chronic low-dose 4'-DMA-7,8-DHF improved motor deficits, reduced brain atrophy, preserved striatal DARPP32, and extended survival. All evidence is preclinical (rodent); no human pharmacokinetic, dose, or safety data exist.":
    "4'-DMA-7,8-DHFは、低分子TrkB作動薬である7,8-ジヒドロキシフラボン（7,8-DHF）の合成誘導体です。4'-ジメチルアミノ置換基により、親化合物よりも高いTrkB作動活性を持ち、動物ではTrkBの活性化がより強く長く続き、抗アポトーシス活性も高くなっています。マウスでは、長期の経口投与が海馬の神経新生を促進し、顕著な抗うつ作用をもたらします。ハンチントン病のマウスモデルでは、低用量の4'-DMA-7,8-DHFの長期投与により、運動障害が改善し、脳萎縮が軽減し、線条体のDARPP32が保たれ、生存期間が延長しました。すべての証拠は前臨床（げっ歯類）のもので、ヒトでの薬物動態、用量、安全性のデータは存在しません。",
    # Niraparib / ニラパリブ
    "Inhibitor of the poly(ADP-ribose) polymerase enzymes PARP-1 and PARP-2, raising formation of PARP-DNA complexes.":
    "ポリ（ADP-リボース）ポリメラーゼ酵素であるPARP-1とPARP-2の阻害薬で、PARP-DNA複合体の形成を増加させます。",
    # Decitabine / デシタビン
    "Incorporates into DNA after phosphorylation and inhibits DNA methyltransferase, causing DNA hypomethylation.":
    "リン酸化を受けた後にDNAに取り込まれ、DNAメチルトランスフェラーゼを阻害して、DNAの低メチル化を引き起こします。",
    # Topotecan / トポテカン
    "Binds the topoisomerase I-DNA complex and blocks religation of single-strand DNA breaks.":
    "トポイソメラーゼI-DNA複合体に結合し、一本鎖DNA切断の再結合を阻害します。",
    # 25C-NBOMe
    "5-HT2A Receptor Agonist (High Potency)":
    "5-HT2A受容体作動薬（高力価）",
    # 25C-NBOMe
    "An N-benzylmethoxy (NBOMe) phenethylamine reported as a partial agonist at 5-HT2A receptors, with very high potency: it is active at microgram doses. Overdose risk is high, and acute toxicity and fatalities are reported.":
    "N-ベンジルメトキシ（NBOMe）フェネチルアミンで、5-HT2A受容体の部分作動薬と報告されています。効力が非常に高く、マイクログラム単位の用量で活性を示します。過剰摂取のリスクが高く、急性毒性や死亡例が報告されています。",
    # 4-Chloroamphetamine
    "4-Chloroamphetamine acts as a releasing agent for the monoamine neurotransmitter serotonin. At higher doses it depletes serotonin in the brain.\n\nAdditionally, a reduction in tryptophan hydroxylase activity has been observed.":
    "4-クロロアンフェタミンは、モノアミン神経伝達物質であるセロトニンの放出薬として作用します。用量が多くなると、脳内のセロトニンを枯渇させます。\n\nさらに、トリプトファン水酸化酵素活性の低下も観察されています。",
    # Naphyrone
    "Serotonin–Norepinephrine–Dopamine Reuptake Inhibitor (Pyrovalerone Cathinone)":
    "セロトニン・ノルアドレナリン・ドパミン再取り込み阻害薬（ピロバレロン系カチノン）",
    # Naphyrone
    "A pyrrolidine cathinone derived from pyrovalerone that blocks all three monoamine transporters: a triple reuptake inhibitor, with high affinity at the serotonin transporter as well as the norepinephrine and dopamine transporters. The serotonergic component separates it from the dopamine-norepinephrine-selective pyrovalerone cathinones such as α-PVP and MDPV.":
    "ピロバレロンから派生したピロリジン系カチノンで、3種類のモノアミントランスポーターをすべて阻害します。ノルアドレナリントランスポーターとドパミントランスポーターに加え、セロトニントランスポーターにも高い親和性を持つ三重再取り込み阻害薬です。このセロトニン作動性の要素が、α-PVPやMDPVなど、ドパミンとノルアドレナリンに選択的なピロバレロン系カチノンとの違いです。",
    # Mitotane / ミトタン
    "Adrenal cytotoxic agent that modifies peripheral steroid metabolism and directly suppresses the adrenal cortex.":
    "副腎に対する細胞毒性を持つ薬で、末梢でのステロイド代謝を変化させ、副腎皮質を直接抑制します。",
    # Darifenacin / ダリフェナシン
    "Competitive muscarinic antagonist with 9- to 59-fold greater affinity for M3 than for other muscarinic subtypes.":
    "競合的ムスカリン受容体拮抗薬で、M3受容体に対する親和性は他のムスカリン受容体サブタイプの9〜59倍です。",
    # Rasburicase / ラスブリカーゼ
    "Catalyzes enzymatic oxidation of uric acid to the more soluble metabolite allantoin.":
    "尿酸を、より溶けやすい代謝物であるアラントインへ酸化する酵素反応を触媒します。",
    # Verteporfin / ベルテポルフィン
    "Light-activated porphyrin generating singlet oxygen and oxygen radicals that damage neovascular endothelium and occlude vessels.":
    "光によって活性化されるポルフィリンで、一重項酸素と酸素ラジカルを生成します。これらが新生血管の内皮を傷害し、血管を閉塞させます。",
    # Tolbutamide / トルブタミド
    "Stimulates the release of insulin from pancreatic beta cells.":
    "膵β細胞からのインスリン放出を刺激します。",
    # Trimethobenzamide
    "Thought to act at the chemoreceptor trigger zone in the medulla oblongata.":
    "延髄の化学受容器引金帯に作用すると考えられています。",
    # Diclazepam / ジクラゼパム
    "Benzodiazepines produce their effects by binding to the benzodiazepine receptor site and acting on GABA receptors, amplifying the efficiency and effects of the neurotransmitter gamma-aminobutyric acid (GABA). Because this site is the most prolific inhibitory receptor system in the brain, its modulation produces diclazepam's sedative (or anxiolytic) effects on the nervous system.\n\nDiclazepam has an elimination half-life of about 42 hours and is metabolized in the body by N-demethylation to delorazepam, which can be detected in urine for up to 6 days after administration. Other metabolites detected in urine include lorazepam and lormetazepam, detectable for up to 19 and 11 days respectively, which indicates that hydroxylation by cytochrome P450 enzymes occurs alongside N-demethylation.\n\nThe anticonvulsant properties of benzodiazepines may be partly or wholly due to binding at voltage-dependent sodium channels rather than at benzodiazepine receptors.":
    "ベンゾジアゼピン系薬は、ベンゾジアゼピン受容体部位に結合してGABA受容体に作用し、神経伝達物質γ-アミノ酪酸（GABA）の効率と作用を増強することで効果を発揮します。この部位は脳内で最も豊富な抑制性受容体系であるため、その調節によって、神経系に対するジクラゼパムの鎮静（または抗不安）作用が生じます。\n\nジクラゼパムの消失半減期は約42時間で、体内ではN-脱メチル化によってデロラゼパムに代謝されます。デロラゼパムは、使用後最大6日間、尿中から検出されることがあります。尿中で検出されるその他の代謝物にはロラゼパムとロルメタゼパムがあり、それぞれ最大19日間、11日間検出されることがあります。このことは、N-脱メチル化と並行して、シトクロムP450酵素による水酸化も起こることを示しています。\n\nベンゾジアゼピン系薬の抗けいれん作用は、その一部または全部が、ベンゾジアゼピン受容体ではなく電位依存性ナトリウムチャネルへの結合による可能性があります。",
    # Flubromazepam / フルブロマゼパム
    "Flubromazepam has been shown to be both risky and of value to humans, as it can be used as a pain reliever: its muscle-relaxant effect can ease pain. Although its exact pharmacological activity has not been confirmed, existing research appears to show some potential for anxiety suppression, sedation, and muscle relaxation.\n\nBenzodiazepines produce their effects by binding to the benzodiazepine receptor site and acting on the receptor to amplify the efficiency and effects of the neurotransmitter gamma-aminobutyric acid (GABA). Because this site is the most abundant inhibitory receptor system in the brain, its modulation produces flubromazepam's sedative effects on the nervous system.\n\nThe anticonvulsant properties of benzodiazepines may be partly or wholly due to binding at voltage-dependent sodium channels rather than at benzodiazepine receptors.":
    "フルブロマゼパムは、人にとってリスクと有用性の両方を持つことが示されています。筋弛緩作用によって痛みが和らぐことがあり、鎮痛目的で使用できるためです。正確な薬理活性は確認されていませんが、既存の研究では、不安の抑制、鎮静、筋弛緩についてある程度の可能性が示されているようです。\n\nベンゾジアゼピン系薬は、ベンゾジアゼピン受容体部位に結合して受容体に作用し、神経伝達物質γ-アミノ酪酸（GABA）の効率と作用を増強することで効果を発揮します。この部位は脳内で最も豊富な抑制性受容体系であるため、その調節によって、神経系に対するフルブロマゼパムの鎮静作用が生じます。\n\nベンゾジアゼピン系薬の抗けいれん作用は、その一部または全部が、ベンゾジアゼピン受容体ではなく電位依存性ナトリウムチャネルへの結合による可能性があります。",
    # 5-MeO-AMT
    "The psychedelic effects of 5-MeO-αMT are believed to arise from its activity as a partial agonist at 5-HT receptors. The precise role of these interactions and how they produce the psychedelic experience remain poorly understood.\n\n5-MeO-αMT also inhibits the reuptake of monoamines (dopamine, serotonin, and norepinephrine) and stimulates their release.":
    "5-MeO-αMTのサイケデリック作用は、5-HT受容体での部分作動薬としての活性によって生じると考えられています。これらの相互作用の正確な役割や、それがどのようにサイケデリック体験をもたらすのかは、まだ十分に解明されていません。\n\n5-MeO-αMTは、モノアミン（ドパミン、セロトニン、ノルアドレナリン）の再取り込みも阻害し、その放出を促進します。",
    # Rifabutin / リファブチン
    "Inhibits DNA-dependent RNA polymerase in susceptible bacterial strains.":
    "感受性のある細菌株のDNA依存性RNAポリメラーゼを阻害します。",
    # Meprylcaine / メプリルカイン
    "Sodium channel blocker (local anesthetic) + relatively potent monoamine transporter inhibition (DA/NE/5-HT reuptake). Its stimulant properties distinguish it from purely local-anesthetic benzoates.":
    "ナトリウムチャネル遮断薬（局所麻酔薬）であり、モノアミントランスポーターも比較的強く阻害します（ドパミン、ノルアドレナリン、5-HTの再取り込み）。この中枢神経刺激作用が、局所麻酔作用のみを示す安息香酸エステル類との違いです。",
    # Meprylcaine / メプリルカイン
    "Aminoester (benzoate) local anesthetic; dimethocaine-related (4-aminobenzoate scaffold). Historical dental anesthetic. Unlike purely local-anesthetic benzoates, meprylcaine also inhibits DA, NE, and 5-HT reuptake transporters, generating stimulant properties. Aminoester structure → rapid hydrolysis; short-acting. No recreational dose ranges established.":
    "アミノエステル型（安息香酸エステル）の局所麻酔薬で、ジメトカインと関連します（4-アミノ安息香酸エステル骨格）。歴史的には歯科用麻酔薬として使われていました。局所麻酔作用のみを示す安息香酸エステル類とは異なり、メプリルカインはドパミン、ノルアドレナリン、セロトニン（5-HT）の再取り込みトランスポーターも阻害し、中枢神経刺激作用を示します。アミノエステル構造のため速やかに加水分解され、作用は短時間です。娯楽目的での用量範囲は確立されていません。",
    # 1D-LSD
    "LSD prodrug: its strained cyclobutane ring hydrolyzes to release LSD → 5-HT2A partial agonist.":
    "LSDのプロドラッグです。ひずみのあるシクロブタン環が加水分解されてLSDを放出し、これが5-HT2A受容体部分作動薬として作用します。",
    # 1D-LSD
    "N1-acyl LSD prodrug bearing a 1,2-dimethylcyclobutane-1-carbonyl group. The strained cyclobutane ring reportedly accelerates ester hydrolysis relative to most acyl-LSD prodrugs, producing faster onset. Pharmacological activity is attributed entirely to released LSD. Prodrug conversion half-life has not been formally measured. All LSD-class risks apply: serotonin syndrome with MAOIs/SSRIs/lithium/tramadol, HPPD, full 5-HT2A cross-tolerance.":
    "1,2-ジメチルシクロブタン-1-カルボニル基を持つ、N1-アシル型のLSDプロドラッグです。ひずみのあるシクロブタン環により、多くのアシル型LSDプロドラッグと比べてエステルの加水分解が速まり、効き始めが速くなると報告されています。薬理活性はすべて、放出されたLSDによるものとされています。プロドラッグからの変換半減期は正式には測定されていません。LSD系のリスクはすべて当てはまります。MAOI、SSRI、リチウム、トラマドールとの併用によるセロトニン症候群、幻覚剤持続性知覚障害（HPPD）、5-HT2A受容体を介した完全な交差耐性などです。",
    # Fluvastatin / フルバスタチン
    "Fluvastatin sodium is a competitive inhibitor of HMG-CoA reductase, the rate limiting enzyme that converts 3-hydroxy-3-methylglutaryl-coenzyme A (HMG-CoA) to mevalonate, a precursor of sterols, including cholesterol. The inhibition of cholesterol biosynthesis reduces the cholesterol in hepatic cells, which stimulates the synthesis of LDL receptors and thereby increases the uptake of LDL particles. The end result of these biochemical processes is a reduction of the plasma cholesterol concentration.":
    "フルバスタチンナトリウムは、HMG-CoA還元酵素の競合的阻害薬です。この酵素は、3-ヒドロキシ-3-メチルグルタリルCoA（HMG-CoA）を、コレステロールを含むステロール類の前駆体であるメバロン酸へ変換する律速酵素です。コレステロール生合成が阻害されると肝細胞内のコレステロールが減少し、LDL受容体の合成が促され、LDL粒子の取り込みが増加します。これらの生化学的過程の最終的な結果として、血漿コレステロール濃度が低下します。",
    # Paricalcitol / パリカルシトール
    "Vitamin D analog binding the vitamin D receptor, inhibiting parathyroid hormone synthesis and secretion.":
    "ビタミンD類似体で、ビタミンD受容体に結合し、副甲状腺ホルモンの合成と分泌を抑制します。",
    # Pentylone
    "Virtually no data exist on the pharmacokinetics and pharmacodynamics of MDNMP and other substituted cathinones in humans. Similarly to amphetamines, synthetic cathinones produce their stimulant and sympathomimetic effects by increasing the concentration of catecholamines — such as dopamine, serotonin, and norepinephrine — in the synaptic cleft. These molecules inhibit monoamine reuptake transporters, thereby slowing the clearance of these neurotransmitters from the synapse. They may additionally promote the release of biogenic amines from intracellular stores.\n\nCompared to amphetamines, synthetic cathinones generally cross the blood-brain barrier less readily, as the β-keto group increases the polarity of the molecule. Unlike other synthetic cathinones, pyrrolidine derivatives cross the blood-brain barrier more easily because the pyrrolidine ring confers lower polarity on these molecules. Research on the metabolism of synthetic cathinones indicates that they undergo N-demethylation, reduction of the keto group to a hydroxyl group, and oxidation of the alkyl substituents on the ring.":
    "ヒトにおけるMDNMPやその他の置換カチノンの薬物動態と薬力学については、データがほとんど存在しません。合成カチノンはアンフェタミン系と同様に、シナプス間隙のドパミン、セロトニン、ノルアドレナリンなどのカテコールアミン濃度を高めることで、中枢神経刺激作用と交感神経様作用を示します。これらの分子はモノアミン再取り込みトランスポーターを阻害し、シナプスからの神経伝達物質の除去を遅らせます。さらに、細胞内の貯蔵部位からの生体アミンの放出を促進する可能性もあります。\n\n合成カチノンは、β-ケト基によって分子の極性が高くなるため、一般にアンフェタミン系よりも血液脳関門を通過しにくいとされています。他の合成カチノンとは異なり、ピロリジン誘導体は、ピロリジン環によって分子の極性が低くなるため、血液脳関門をより通過しやすくなります。合成カチノンの代謝に関する研究では、N-脱メチル化、ケト基のヒドロキシ基への還元、環上のアルキル置換基の酸化を受けることが示されています。",
    # Bexarotene / ベキサロテン
    "Selectively binds and activates the retinoid X receptors RXR-alpha, RXR-beta and RXR-gamma, which act as transcription factors.":
    "レチノイドX受容体であるRXR-α、RXR-β、RXR-γに選択的に結合して活性化します。これらの受容体は転写因子として機能します。",
    # Arformoterol / アルフォルモテロール
    "The (R,R)-enantiomer of formoterol, a selective long-acting beta-2 adrenergic receptor agonist.":
    "選択的長時間作用型β2アドレナリン受容体作動薬であるホルモテロールの(R,R)-鏡像異性体です。",
    # Fluoprazolam
    "Designer imidazobenzodiazepine; fluorinated analog of loprazolam (NOT flualprazolam, a distinct compound). Described as very high potency in NPS literature; no published Ki/EC50. No validated human dosing data. Loprazolam's half-life cannot be reliably extrapolated to this compound.":
    "デザイナードラッグのイミダゾベンゾジアゼピンで、ロプラゾラムのフッ素化類似体です（別の化合物であるフルアルプラゾラムではありません）。新規精神作用物質（NPS）に関する文献では非常に高力価と記載されていますが、KiやEC50の公表値はありません。ヒトでの検証された用量データもありません。ロプラゾラムの半減期を、この化合物にそのまま当てはめることはできません。",
    # DMNPC
    "Piperidine-based stimulant synthesized from arecoline. The 3S,4S enantiomer is most active; the 3R,4S enantiomer has the highest SERT selectivity. Acts by monoamine reuptake inhibition with no releasing-agent activity and no opioid receptor activity. No human pharmacological data. Significant serotonin syndrome risk in combination with MAOIs or other serotonergic agents.":
    "アレコリンから合成される、ピペリジン系の中枢神経刺激薬です。3S,4S体が最も活性が高く、3R,4S体はSERT選択性が最も高いとされています。モノアミン再取り込み阻害によって作用し、放出薬としての活性やオピオイド受容体への活性はありません。ヒトでの薬理学的データはありません。MAOIや他のセロトニン作用薬との併用では、セロトニン症候群の重大なリスクがあります。",
    # Tropacocaine
    "Sodium channel blocker (local anesthesia) + weaker DAT inhibitor than cocaine; tropane alkaloid naturally occurring in some Erythroxylum species.":
    "ナトリウムチャネル遮断薬（局所麻酔作用）であり、コカインより弱いDAT阻害薬でもあります。一部のコカノキ属（Erythroxylum）植物に天然に含まれるトロパンアルカロイドです。",
    # Tropacocaine
    "Descarbomethoxycocaine; pseudotropine benzoate. Na-channel block provides local anesthetic activity. DAT inhibition weaker than cocaine. Naturally occurs in some Erythroxylum species; documented as a street-cocaine cutting agent and contaminant. Ester structure → rapid hydrolysis by plasma esterases; short-acting. No formal human PK study. Cocaine analogue control applies in most jurisdictions.":
    "デスカルボメトキシコカイン、すなわちプソイドトロピンの安息香酸エステルです。ナトリウムチャネルの遮断により局所麻酔作用を示します。DAT阻害作用はコカインより弱いです。一部のコカノキ属（Erythroxylum）植物に天然に含まれ、路上で流通するコカインの増量剤や混入物としても記録されています。エステル構造のため血漿エステラーゼによって速やかに加水分解され、作用は短時間です。ヒトでの正式な薬物動態試験はありません。ほとんどの法域で、コカイン類似体としての規制が適用されます。",
    # Defibrotide Sodium / デフィブロチドナトリウム
    "Enhances plasmin's hydrolysis of fibrin clots and raises endothelial t-PA and thrombomodulin expression.":
    "プラスミンによるフィブリン血栓の加水分解を促進し、血管内皮のt-PAとトロンボモジュリンの発現を高めます。",
    # Travoprost / トラボプロスト
    "Selective FP prostanoid receptor agonist believed to raise uveoscleral outflow.":
    "選択的プロスタノイドFP受容体作動薬で、ぶどう膜強膜流出を増加させると考えられています。",
    # Deferiprone / デフェリプロン
    "Chelating agent binding ferric iron in neutral 3:1 complexes stable across a wide pH range.":
    "三価鉄と結合して中性の3:1錯体を形成するキレート剤です。この錯体は幅広いpH範囲で安定です。",
    # Escaline / エスカリン
    "Escaline is known to possess agonist activity at the serotonin 5-HT2A receptor approximately 5–8 times more potent than that of mescaline. The effects of this compound are believed to derive from its activity as a partial agonist at 5-HT2 receptors. However, the precise mechanism by which these interactions produce the psychedelic experience remains poorly understood.":
    "エスカリンはセロトニン5-HT2A受容体に対する作動薬活性を持ち、その効力はメスカリンの約5〜8倍であることが知られています。この化合物の作用は、5-HT2受容体での部分作動薬としての活性に由来すると考えられています。ただし、これらの相互作用がどのようにサイケデリック体験をもたらすのか、その正確な機序はまだ十分に解明されていません。",
    # 1BP-LSD
    "Presumed LSD prodrug via boronate ester hydrolysis → 5-HT2A partial agonist; boron toxicology completely unstudied.":
    "ボロン酸エステルの加水分解を経るLSDプロドラッグと推定され、放出されたLSDが5-HT2A受容体部分作動薬として作用すると考えられます。ホウ素に関する毒性はまったく研究されていません。",
    # 1BP-LSD
    "First boron-containing LSD prodrug (distinct from 1B-LSD which is 1-butanoyl-LSD). Boronate ester hydrolysis rate unknown; potency vs LSD empirically uncharacterized (mass-ratio claims of ≈100 µg LSD-equivalents are unvalidated). Emerged Dec 2025 as successor to banned 1S-LSD. Boron-specific toxicological profile is entirely unstudied.":
    "ホウ素を含む初のLSDプロドラッグです（1-ブタノイル-LSDである1B-LSDとは別の物質です）。ボロン酸エステルの加水分解速度は不明で、LSDに対する効力も実験的には明らかにされていません（質量比に基づく「LSD換算で約100 µg」という主張は検証されていません）。禁止された1S-LSDの後継として、2025年12月に登場しました。ホウ素に特有の毒性プロファイルは、まったく研究されていません。",
    # NBOC-DMT
    "N1-Boc thermolabile prodrug of DMT; inactive until pyrolysis (~150–200 °C) or acid conditions cleave the Boc group, releasing DMT (5-HT2A agonist, σ1 ligand).":
    "N1位がBoc化された、熱に不安定なDMTのプロドラッグです。熱分解（約150〜200 °C）または酸性条件でBoc基が切断されてDMT（5-HT2A受容体作動薬、σ1受容体リガンド）が放出されるまでは不活性です。",
    # NBOC-DMT
    "'NB-' prefix denotes N1-tert-butoxycarbonyl (NOT N-benzyl). The intact molecule is not itself active; the Boc group must be cleaved (pyrolysis/smoking or acid) to release DMT. Oral administration is inactive with or without an MAOI, because any absorbed intact compound must still be cleaved to DMT. Claimed oral activity is unvalidated. Because the Boc-protected form is unscheduled, it is a common legal precursor form of DMT. No pharmacokinetic study or validated human dosing for the Boc compound.":
    "接頭辞「NB-」はN1-tert-ブトキシカルボニルを意味します（N-ベンジルではありません）。元の分子そのものには活性がなく、DMTを放出するには、熱分解（喫煙）または酸によってBoc基が切断される必要があります。吸収された未変化の化合物もDMTへ切断されなければならないため、MAOIの有無にかかわらず、経口摂取では不活性です。経口で活性があるという主張は検証されていません。Boc保護体は規制対象に指定されていないため、DMTの合法的な前駆体として一般的に用いられる形態です。Boc化合物については、薬物動態試験もヒトでの検証された用量もありません。",
    # Flephedrone / フレフェドロン
    "Given its chemical structure, flephedrone most likely acts as a releasing agent and reuptake inhibitor of the monoamine neurotransmitters dopamine, serotonin, and norepinephrine. The pharmacological profile of flephedrone is likely similar to that of mephedrone.":
    "化学構造から考えると、フレフェドロンはモノアミン神経伝達物質であるドパミン、セロトニン、ノルアドレナリンの放出薬および再取り込み阻害薬として作用する可能性が高いです。薬理学的プロファイルは、メフェドロンと類似していると考えられます。",
    # Emylcamate
    "Carbamate ester anxiolytic and muscle relaxant developed by Merck (1961). Former brand names: Striatran, Striatal. Fast-onset CNS depression; meprobamate-class mechanism (GABAergic/barbiturate-like). Discontinued/obsolete. Additive CNS and respiratory depression with alcohol, benzodiazepines, and opioids. Overdose risk. Meprobamate-class control in many countries.":
    "メルク社が開発した（1961年）、カルバミン酸エステル系の抗不安薬・筋弛緩薬です。過去の商品名にはStriatranとStriatalがあります。中枢神経抑制作用の効き始めは速く、作用機序はメプロバメート系（GABA作動性／バルビツール酸系様）です。すでに販売が中止され、使われなくなっています。アルコール、ベンゾジアゼピン系薬、オピオイドと併用すると、中枢神経抑制と呼吸抑制が相加的に強まります。過剰摂取のリスクがあります。多くの国でメプロバメート系として規制されています。",
    # Combined Ring Contraceptive、Combined Patch Contraceptive、Combined Oral Contraceptive
    "Combines an estrogen and progestin to block ovulation, thicken cervical mucus, and thin the uterine lining.":
    "エストロゲンとプロゲスチンを組み合わせることで、排卵を抑え、子宮頸管粘液の粘度を高め、子宮内膜を薄くします。",
    # Deschloroetizolam / デスクロロエチゾラム
    "Thienodiazepines produce their effects by binding to the benzodiazepine receptor site and amplifying the efficiency and effects of the neurotransmitter gamma-aminobutyric acid (GABA) at its receptor. Because this site is the most prolific inhibitory receptor system in the brain, its modulation produces deschloroetizolam's sedative effects on the nervous system.":
    "チエノジアゼピン系薬は、ベンゾジアゼピン受容体部位に結合し、受容体における神経伝達物質γ-アミノ酪酸（GABA）の効率と作用を増強することで効果を発揮します。この部位は脳内で最も豊富な抑制性受容体系であるため、その調節によって、神経系に対するデスクロロエチゾラムの鎮静作用が生じます。",
    # 3-Me-PCP / 3-メチル-PCP
    "Piperidine-substituted arylcyclohexylamine; 3-methyl substitution on the phenyl ring (meta). Confirmed NMDA antagonist by class pharmacology. Structurally distinct from 3-MeO-PCP (methoxy vs methyl), so do not transfer doses. First reported to UK forensic services. PCP-family dissociatives carry high psychosis/mania risk, bladder toxicity with chronic use, and dangerous respiratory depression with CNS depressants/opioids.":
    "ピペリジン置換アリールシクロヘキシルアミンで、フェニル環の3位（メタ位）にメチル基を持ちます。同系統の薬理からNMDA受容体拮抗薬であることが確認されています。3-MeO-PCPとは構造が異なる（メトキシ基とメチル基の違い）ため、用量をそのまま当てはめないでください。英国の法科学機関に初めて報告されました。PCP系の解離性物質は、精神病・躁状態の高いリスク、慢性使用による膀胱毒性、中枢神経抑制薬やオピオイドとの併用による危険な呼吸抑制を伴います。",
    # 3-Me-PCP / 3-メチル-PCP
    "3-Me-PCP acts as an NMDA receptor antagonist. NMDA (N-methyl-D-aspartate) receptors are a specific subtype of glutamate receptor that regulate the transmission of electrical signals between neurons in the brain and spinal cord; signals can only pass through when the receptor is in an open state.\n\nDissociatives suppress the normal function of NMDA receptors by binding to and blocking them. This disruption of neural network activity leads to a loss of normal cognitive and emotional processing, psychomotor dysfunction, anesthesia, and ultimately a state analogous to a \"K-hole.\"\n\nThe closely related compound 3-Me-PCPy is known to be a triple reuptake inhibitor, and 3-Me-PCP may share this pharmacological property.":
    "3-メチル-PCPは、NMDA受容体拮抗薬として作用します。NMDA（N-メチル-D-アスパラギン酸）受容体はグルタミン酸受容体の特定のサブタイプで、脳と脊髄のニューロン間の電気信号の伝達を調節しています。信号は、受容体が開いた状態のときにのみ通過できます。\n\n解離性物質は、NMDA受容体に結合して遮断することで、その正常な機能を抑制します。こうした神経ネットワーク活動の乱れにより、正常な認知・感情処理の喪失、精神運動機能の障害、麻酔状態が生じ、最終的には「Kホール」に似た状態に至ります。\n\n近縁の化合物である3-メチル-PCPyは三重再取り込み阻害薬であることが知られており、3-メチル-PCPもこの薬理学的性質を共有している可能性があります。",
    # Miglustat / ミグルスタット
    "Competitive reversible inhibitor of glucosylceramide synthase, lowering glycosphingolipid synthesis.":
    "グルコシルセラミド合成酵素の競合的かつ可逆的な阻害薬で、スフィンゴ糖脂質の合成を減少させます。",
    # Idarubicin / イダルビシン
    "DNA-intercalating anthracycline that inhibits nucleic acid synthesis and interacts with topoisomerase II.":
    "DNAにインターカレートするアントラサイクリン系薬で、核酸合成を阻害し、トポイソメラーゼIIと相互作用します。",
    # Salsalate / サルサレート
    "Weakly inhibits COX enzymes and blocks NF-kB activation, reducing prostaglandin production and inflammation.":
    "COX酵素を弱く阻害するとともにNF-κBの活性化を遮断し、プロスタグランジン産生と炎症を抑えます。",
    # Cilastatin / シラスタチン
    "Renal dehydropeptidase inhibitor that limits the renal metabolism of imipenem.":
    "腎デヒドロペプチダーゼ阻害薬で、腎臓でのイミペネムの代謝を抑えます。",
    # Rolicyclidine
    "PCPy is an NMDA receptor antagonist. NMDA receptors allow electrical signals to pass between neurons in the brain and spinal cord; for a signal to pass, the receptor must remain open. Dissociatives act by blocking NMDA receptors and forcing them closed. This disconnection of neurons results in loss of sensation, difficulty moving, and ultimately a state nearly equivalent to the well-known K-hole.\n\nPCPy likely shares biochemical properties with PCP, including antagonism at NMDA receptors and PCP2 glutamate receptors, activity as a sigma-1 receptor agonist, and modulation of the serotonin transporter; the latter may account for some of its pupil-dilating effects.\n\nIn animals, PCPy induces ataxia at a potency roughly equivalent to that of PCP.":
    "PCPyはNMDA受容体拮抗薬です。NMDA受容体は、脳と脊髄のニューロン間で電気信号が伝わるようにしており、信号が通過するには受容体が開いたままでいる必要があります。解離性物質は、NMDA受容体を遮断して強制的に閉じることで作用します。こうしてニューロン間のつながりが断たれることで、感覚の喪失、動きにくさが生じ、最終的にはよく知られたKホールにほぼ等しい状態に至ります。\n\nPCPyは、NMDA受容体およびPCP2グルタミン酸受容体での拮抗作用、σ1受容体作動薬としての活性、セロトニントランスポーターの調節など、PCPと生化学的性質を共有している可能性が高いです。このうち最後の作用が、散瞳作用の一部を説明する可能性があります。\n\n動物では、PCPyはPCPとほぼ同等の効力で運動失調を引き起こします。",
    # 2C-EF
    "The psychedelic effects of 2C-EF are believed to stem from its activity as a partial agonist at 5-HT receptors. The precise role of these interactions, and how they give rise to the psychedelic experience, remains an active area of scientific investigation.":
    "2C-EFのサイケデリック作用は、5-HT受容体での部分作動薬としての活性に由来すると考えられています。これらの相互作用の正確な役割や、それがどのようにサイケデリック体験を生じさせるのかについては、現在も科学的研究が活発に続けられています。",
    # IHCH-7113
    "IHCH-7113 is a 5-HT2A receptor agonist. In mouse studies it induces a head-twitch response comparable to that of DOI or LSD, and this response is blocked by the 5-HT2A receptor antagonist volinanserin.":
    "IHCH-7113は5-HT2A受容体作動薬です。マウスを用いた研究では、DOIやLSDに匹敵する首振り反応を引き起こし、この反応は5-HT2A受容体拮抗薬のボリナンセリンによって遮断されます。",
    # CL-218,872
    "α1(BZ1)-selective partial agonist at the GABA-A benzodiazepine binding site; triazolopyridazine scaffold (NOT a benzodiazepine structurally). Historical tool compound for dissecting α1-mediated sedation from α2-mediated anxiolysis.":
    "GABA-A受容体のベンゾジアゼピン結合部位における、α1（BZ1）選択的部分作動薬です。トリアゾロピリダジン骨格を持ち、構造上はベンゾジアゼピンではありません。α1を介する鎮静作用とα2を介する抗不安作用を区別するための研究用化合物として、歴史的に用いられてきました。",
    # CL-218,872
    "Triazolopyridazine (not a benzodiazepine). Historically used as a research tool to pharmacologically dissect α1 (BZ1)-mediated sedation/amnesia from α2 (BZ2)-mediated anxiolysis, preceding zolpidem as a selective α1 tool. Zolpidem-like selectivity profile but lower maximal efficacy (partial agonism). No human studies.":
    "トリアゾロピリダジン系の化合物です（ベンゾジアゼピンではありません）。α1（BZ1）を介する鎮静・健忘作用とα2（BZ2）を介する抗不安作用を薬理学的に区別するための研究用ツールとして歴史的に使用され、α1選択的ツールとしてはゾルピデムに先行するものでした。ゾルピデムに似た選択性プロファイルを持ちますが、最大効力はより低いです（部分作動作用）。ヒトでの研究はありません。",
    # Miglitol / ミグリトール
    "Reversible inhibitor of membrane-bound intestinal alpha-glucosidase enzymes, slowing hydrolysis of oligosaccharides to glucose.":
    "腸の膜結合型αグルコシダーゼ酵素の可逆的阻害薬で、オリゴ糖からブドウ糖への加水分解を遅らせます。",
    # Balsalazide
    "A prodrug of mesalamine acting locally on colonic mucosa, blocking production of arachidonic acid metabolites.":
    "大腸粘膜に局所的に作用するメサラジンのプロドラッグで、アラキドン酸代謝物の産生を阻害します。",
    # Doripenem
    "Doripenem is an antibacterial drug.":
    "ドリペネムは抗菌薬です。",
    # Retapamulin / レタパムリン
    "Altabax is an antibacterial agent.":
    "Altabaxは抗菌薬です。",
    # Polycarbophil
    "Absorbs water in the intestine as an insoluble fiber, softening and bulking the stool.":
    "不溶性食物繊維として腸内で水分を吸収し、便を軟らかくしてかさを増やします。",
    # Methylnaphthidate
    "Methylnaphthidate is believed to act primarily as a monoamine triple reuptake inhibitor: it binds to and partially blocks the transporter proteins normally responsible for clearing dopamine, norepinephrine, and serotonin from the synaptic cleft. The resulting rise, particularly in reward pathways, produces stimulant and euphoric effects.":
    "メチルナフチデートは、主にモノアミンの三重再取り込み阻害薬として作用すると考えられています。通常はシナプス間隙からドパミン、ノルアドレナリン、セロトニンを除去しているトランスポータータンパク質に結合し、部分的に阻害します。その結果、特に報酬系でこれらの濃度が上昇し、中枢神経刺激作用と多幸感が生じます。",
    # Nelarabine / ネララビン
    "Prodrug converted to ara-GTP, which incorporates into DNA and inhibits DNA synthesis.":
    "ara-GTPに変換されるプロドラッグです。ara-GTPはDNAに取り込まれ、DNA合成を阻害します。",
    # Pynazolam
    "GABA-A positive allosteric modulator (triazolobenzodiazepine); in-silico QSAR suggests high potency. First described 1970s (Sternbach); never marketed.":
    "GABA-A受容体陽性アロステリック調節薬（トリアゾロベンゾジアゼピン系）です。in silicoの定量的構造活性相関（QSAR）では、高い力価が示唆されています。1970年代に初めて記載され（スターンバック）、販売されたことはありません。",
    # Pynazolam
    "Triazolo-fused 1,4-benzodiazepine; enhances GABA-A chloride currents at the benzodiazepine site. In-silico QSAR indicates triazolobenzodiazepines are among the most potent BZD subclass. No published binding affinity data; no human pharmacokinetic data. First described by Sternbach in the 1970s; never developed or marketed.":
    "トリアゾール環が縮合した1,4-ベンゾジアゼピンで、ベンゾジアゼピン結合部位でGABA-A受容体の塩化物イオン電流を増強します。in silicoのQSARでは、トリアゾロベンゾジアゼピン系はベンゾジアゼピンの中でも最も力価の高いサブクラスの一つであることが示されています。結合親和性の公表データはなく、ヒトでの薬物動態データもありません。1970年代にスターンバックによって初めて記載されましたが、開発も販売もされませんでした。",
    # VIP / 血管作動性腸管ペプチド
    "VPAC1/VPAC2 GPCR agonist.":
    "VPAC1／VPAC2受容体（GPCR）作動薬です。",
    # VIP / 血管作動性腸管ペプチド
    "28-residue neuropeptide of the secretin/glucagon family. Agonism of the VPAC1 and VPAC2 G-protein-coupled receptors produces vasodilation, bronchodilation, immune modulation and neuroprotection.":
    "セクレチン／グルカゴンファミリーに属する、28残基の神経ペプチドです。Gタンパク質共役受容体であるVPAC1とVPAC2を活性化し、血管拡張、気管支拡張、免疫調節、神経保護をもたらします。",
    # Belinostat / ベリノスタット
    "Histone deacetylase inhibitor, causing accumulation of acetylated histones at nanomolar concentrations.":
    "ヒストン脱アセチル化酵素阻害薬で、ナノモル濃度でアセチル化ヒストンを蓄積させます。",
    # Vorapaxar / ボラパキサル
    "Reversible antagonist of the platelet protease-activated receptor-1, blocking thrombin-induced platelet aggregation.":
    "血小板のプロテアーゼ活性化受容体-1（PAR-1）の可逆的拮抗薬で、トロンビンによる血小板凝集を阻害します。",
    # Indacaterol-Glycopyrrolate
    "Indacaterol activates beta-2 adrenergic receptors and glycopyrrolate blocks muscarinic receptors in the airways, relaxing airway smooth muscle.":
    "インダカテロールは気道のβ2アドレナリン受容体を活性化し、グリコピロニウムは気道のムスカリン受容体を遮断することで、気道平滑筋を弛緩させます。",
    # Eliglustat / エリグルスタット
    "Specific inhibitor of glucosylceramide synthase (IC50 = 10 ng/mL).":
    "グルコシルセラミド合成酵素の特異的阻害薬です（IC50 = 10 ng/mL）。",
    # Tetrofosmin / テトロホスミン
    "Lipophilic cationic complex that diffuses through the cell membrane and is retained by intact mitochondria.":
    "脂溶性の陽イオン性錯体で、細胞膜を拡散して通過し、正常なミトコンドリアに保持されます。",
    # 3-Me-PCE
    "NMDA receptor antagonist (arylcyclohexylamine class); ethyl-substituted N-substituent vs piperidine ring of 3-Me-PCP.":
    "NMDA受容体拮抗薬（アリールシクロヘキシルアミン系）です。窒素上の置換基は、3-メチル-PCPのピペリジン環に対してエチル基です。",
    # 3-Me-PCE
    "N-ethyl-substituted arylcyclohexylamine with 3-methyl phenyl ring substitution. NMDA antagonism confirmed by Wallach et al. 2015. Secondary pharmacology unstudied. First reported to EUDA March 2024. Structurally distinct from 3-MeO-PCE, so do not transfer doses. Same arylcyclohexylamine risk profile as 3-Me-PCP.":
    "フェニル環の3位がメチル化された、N-エチル置換アリールシクロヘキシルアミンです。NMDA受容体拮抗作用は、Wallachら（2015年）によって確認されています。副次的な薬理作用は研究されていません。2024年3月に欧州連合薬物庁（EUDA）へ初めて報告されました。3-MeO-PCEとは構造が異なるため、用量をそのまま当てはめないでください。アリールシクロヘキシルアミン系としてのリスクプロファイルは3-メチル-PCPと同じです。",
    # Urofollitropin
    "Follicle-stimulating hormone preparation that drives ovarian follicular growth and maturation.":
    "卵胞刺激ホルモン製剤で、卵巣における卵胞の発育と成熟を促します。",
    # MPT
    "Presumed 5-HT2A partial agonist (no published binding affinity data); may be inactive orally based on Shulgin self-trials.":
    "5-HT2A受容体部分作動薬と推定されています（結合親和性の公表データはありません）。シュルギンの自己試験によると、経口では不活性の可能性があります。",
    # MPT
    "Substituted tryptamine; N-methyl, N-propyl disubstitution. Crystal structure solved (Chadeayne et al. 2019). Shulgin (TiHKAL #34) reported no effect at oral doses tested; threshold and dose ranges undocumented. Human psychedelic activity unconfirmed. Cross-tolerance with 5-HT2A psychedelics would be expected if psychedelic effects are confirmed.":
    "置換トリプタミンで、窒素上にメチル基とプロピル基を1つずつ持ちます。結晶構造は決定されています（Chadeayneら、2019年）。シュルギン（『TiHKAL』#34）は、試した経口用量では作用がなかったと報告しており、閾値用量と用量範囲は記録されていません。ヒトでのサイケデリック活性は確認されていません。サイケデリック作用が確認された場合は、5-HT2A受容体に作用するサイケデリックとの交差耐性が予想されます。",
    # Becaplermin / ベカプレミン
    "Recombinant platelet-derived growth factor, driving chemotaxis and proliferation of cells involved in wound repair.":
    "遺伝子組換え血小板由来増殖因子で、創傷修復に関わる細胞の遊走と増殖を促進します。",
    # Cortisone acetate / 酢酸コルチゾン
    "Binds nuclear corticosteroid receptors, altering gene expression to reduce inflammatory cytokine production and immune cell activity.":
    "核内のコルチコステロイド受容体に結合し、遺伝子発現を変化させて、炎症性サイトカインの産生と免疫細胞の活性を低下させます。",
    # 1Bz-LSD
    "Presumed LSD prodrug via sequential deethylation (→ 1Bz-LAE) then hydrolysis → LSD; full chain characterized in vitro only.":
    "段階的な脱エチル化（→ 1Bz-LAE）と、それに続くLSDへの加水分解を経るLSDプロドラッグと推定されています。全経路はin vitroでのみ調べられています。",
    # 1Bz-LSD
    "N1-benzoyl LSD (benzoyl = aromatic acyl group; distinct from 1B-LSD which is 1-butanoyl). In vitro: deethylation to 1Bz-LAE confirmed (Azuma et al. 2026, Drug Test Anal); further hydrolysis to LSD presumed. No validated human potency or dose range established.":
    "N1-ベンゾイル-LSDです（ベンゾイル＝芳香族アシル基。1-ブタノイル型である1B-LSDとは別の物質です）。in vitroでは1Bz-LAEへの脱エチル化が確認されており（Azumaら、2026年、Drug Test Anal）、さらにLSDへ加水分解されると推定されています。ヒトでの検証された効力や用量範囲は確立されていません。",
    # LAE-32
    "LAE-32 most likely produces its effects by binding to serotonin receptors in the brain. Like LSD, it may also bind to dopamine receptors.":
    "LAE-32は、脳内のセロトニン受容体に結合することで作用を示す可能性が高いです。LSDと同様に、ドパミン受容体にも結合する可能性があります。",
    # Eloralintide
    "Long-acting selective amylin (calcitonin/amylin) receptor agonist.":
    "長時間作用型の選択的アミリン（カルシトニン／アミリン）受容体作動薬です。",
    # Eloralintide
    "Proprietary acylated amylin analog under investigation for obesity; selective agonism of the amylin receptor promotes satiety and weight loss. Sequence unpublished.":
    "肥満症を対象に研究中の、独自のアシル化アミリン類似体です。アミリン受容体を選択的に活性化し、満腹感と体重減少を促します。配列は公表されていません。",
    # 2-FXiPr
    "Tentative IUPAC: 2-(2-fluorophenyl)-2-(isopropylamino)cyclohexan-1-one. The ortho-fluoro isomer replaces the methoxy group of MXE's pharmacophore. NMR-confirmed as ortho-F isomer. Sibling: 2-FXPr (n-propyl variant). Only a single anecdotal intranasal report exists (nervewing blog, 2025). It is not a validated dose source; it notes rapid tolerance. No CAS/CID available.":
    "暫定的なIUPAC名は2-(2-フルオロフェニル)-2-(イソプロピルアミノ)シクロヘキサン-1-オンです。MXEのファーマコフォアにあるメトキシ基を、オルト位のフッ素に置き換えた異性体です。NMRによりオルトフルオロ異性体であることが確認されています。類縁体には2-FXPr（n-プロピル体）があります。鼻腔内使用の体験報告が1件あるのみです（nervewingのブログ、2025年）。これは検証された用量の情報源ではなく、耐性が速やかに生じることが記されています。CAS番号とCIDはありません。",
    # 2-Me-PiHP
    "Synthetic cathinone, pyrovalerone subgroup (β-keto pyrrolidinophenone). Ortho ring-methyl isomer of α-PiHP. Peer-reviewed DAT IC50 = 7.6 nM (Forensic Sci Int 2025, PMID 40992254). NET not significantly inhibited. Documented in 113 Swedish seizures 2022–2025 and 5 forensic autopsy detections. No established human dose; strong 'no dose / high addiction potential' warning applies.":
    "ピロバレロン系のサブグループに属する合成カチノンです（β-ケトピロリジノフェノン）。α-PiHPの環のオルト位がメチル化された異性体です。査読済み論文によるDATのIC50は7.6 nMです（Forensic Sci Int 2025、PMID 40992254）。NETは有意には阻害されません。2022〜2025年のスウェーデンでの押収113件と、法医解剖での検出5件が記録されています。ヒトでの用量は確立されておらず、「用量情報なし／依存を引き起こす可能性が高い」という強い警告が当てはまります。",
    # Acetaminophen-Codeine
    "Codeine, largely through its metabolite morphine, activates mu-opioid receptors, and acetaminophen reduces prostaglandin synthesis in the brain.":
    "コデインは主に代謝物のモルヒネを介してμオピオイド受容体を活性化し、アセトアミノフェンは脳内のプロスタグランジン合成を抑制します。",
    # Adipotide
    "Pro-apoptotic peptidomimetic targeting white-fat vasculature.":
    "白色脂肪の血管系を標的とする、アポトーシス誘導性のペプチドミメティックです。",
    # Adipotide
    "Homing peptide (CKGGRAKDC) fused via a GG linker to a pro-apoptotic D-amino-acid KLA domain [D(KLAKLAK)2]. Binds prohibitin/ANXA2 on white-adipose endothelium and induces apoptosis of the vasculature supplying fat tissue. Nephrotoxic.":
    "ホーミングペプチド（CKGGRAKDC）を、GGリンカーを介して、D-アミノ酸からなるアポトーシス誘導性のKLAドメイン［D(KLAKLAK)2］に融合したものです。白色脂肪組織の血管内皮にあるプロヒビチン／ANXA2に結合し、脂肪組織に血液を供給する血管系のアポトーシスを誘導します。腎毒性があります。",
    # Amiloride-Hydrochlorothiazide
    "Amiloride blocks epithelial sodium channels in the kidney's collecting duct, and hydrochlorothiazide inhibits the sodium-chloride cotransporter in the distal tubule.":
    "アミロライドは腎臓の集合管にある上皮性ナトリウムチャネルを遮断し、ヒドロクロロチアジドは遠位尿細管のナトリウム・塩化物共輸送体を阻害します。",
    # Apigenin / アピゲニン
    "Low-Affinity GABA-A Benzodiazepine-Site Ligand":
    "GABA-A受容体ベンゾジアゼピン結合部位の低親和性リガンド",
    # Apigenin / アピゲニン
    "Apigenin competitively displaces flunitrazepam from the benzodiazepine site of bovine cortical membranes, weakly, and leaves muscarinic, α1-adrenergic and muscimol binding untouched. Which way it pushes the receptor is unresolved: in mice it was anxiolytic-like without muscle relaxation or anticonvulsant action, while in cultured rat neurons it reduced GABA-activated chloride currents, an effect flumazenil blocked, and its sedative effect in rats was not reversed by flumazenil, pointing to another system. All of these measurements come from animal tissue and animals.":
    "アピゲニンは、ウシ大脳皮質膜のベンゾジアゼピン結合部位からフルニトラゼパムを競合的に、ただし弱く置換します。ムスカリン受容体、α1アドレナリン受容体、ムシモールの結合には影響しません。受容体をどちらの方向に動かすのかは決着していません。マウスでは、筋弛緩作用や抗けいれん作用を伴わずに抗不安様作用を示しました。一方、ラットの培養ニューロンではGABAで活性化される塩化物イオン電流を減少させ、この作用はフルマゼニルによって遮断されました。また、ラットでの鎮静作用はフルマゼニルでは打ち消されず、別の系の関与が示唆されます。これらの測定結果はすべて、動物の組織と動物から得られたものです。",
    # Ashwagandha
    "![](/文件/Withanolide_series.png)\n\nChemical structure of withanolides found in ashwagandha":
    "![](/文件/Withanolide_series.png)\n\nアシュワガンダに含まれるウィタノリド類の化学構造",
    # Azelastine-Fluticasone
    "Azelastine blocks histamine H1 receptors, and fluticasone reduces inflammation by acting on corticosteroid receptors in nasal tissue.":
    "アゼラスチンはヒスタミンH1受容体を遮断し、フルチカゾンは鼻組織のコルチコステロイド受容体に作用して炎症を抑えます。",
    # BAM-15
    "Selective mitochondrial uncoupler; transports protons across the inner mitochondrial membrane without depolarizing the plasma membrane.":
    "選択的ミトコンドリア脱共役剤で、形質膜を脱分極させずに、ミトコンドリア内膜を越えてプロトンを輸送します。",
    # BAM-15
    "Lipophilic weak acid protonophore; dissipates the inner mitochondrial membrane proton-motive force, increasing energy expenditure. Key distinction from DNP: does not depolarize the plasma membrane at therapeutic concentrations in mice, and does not raise body temperature. Oral bioavailability and short half-life measured in mice only; no human PK. Community dosing speculation is based on allometric scaling from mouse and is highly speculative.":
    "脂溶性の弱酸性プロトノフォアで、ミトコンドリア内膜のプロトン駆動力を散逸させ、エネルギー消費を増加させます。DNPとの重要な違いは、マウスでの治療濃度において形質膜を脱分極させず、体温も上昇させない点です。経口バイオアベイラビリティと短い半減期はマウスでのみ測定されており、ヒトでの薬物動態データはありません。コミュニティで推測されている用量はマウスからのアロメトリックスケーリングに基づくもので、きわめて不確かです。",
    # BOD
    "BOD most likely acts as a 5-HT2A receptor agonist.":
    "BODは、5-HT2A受容体作動薬として作用する可能性が最も高いです。",
    # BPC-157 + TB-500
    "Co-administered tissue-repair stack (BPC-157 + Thymosin β4 fragment).":
    "組織修復を目的として併用される組み合わせ（スタック）です（BPC-157＋チモシンβ4フラグメント）。",
    # BPC-157 + TB-500
    "Combination of the pentadecapeptide BPC-157 and the Thymosin β4 fragment TB-500, commonly stacked for soft-tissue and connective-tissue repair. Effects derive from each component's individual healing/angiogenic activity.":
    "15アミノ酸からなるペプチドBPC-157と、チモシンβ4フラグメントTB-500の組み合わせで、軟部組織や結合組織の修復を目的として一般的に併用されます。作用は、各成分が個別に持つ治癒・血管新生活性に由来します。",
    # Benadryl Cough Formula
    "An Indian cough syrup of diphenhydramine, ammonium chloride and sodium citrate: the diphenhydramine blocks H1 and muscarinic receptors, and the two salts thin and loosen airway secretions.":
    "ジフェンヒドラミン、塩化アンモニウム、クエン酸ナトリウムを含むインドの咳止めシロップです。ジフェンヒドラミンはH1受容体とムスカリン受容体を遮断し、2種類の塩は気道分泌物を薄めて出しやすくします。",
    # Blue Lotus
    "Aporphine is considered the primary active constituent; it is a dopamine receptor agonist acting at both D1 and D2 receptors. Nuciferine is another important alkaloid: it acts as an antagonist at 5-HT2A, 5-HT, and 5-HT receptors while simultaneously acting as a partial agonist at D2, D5, and 5-HT receptors, and as a full agonist at 5-HT and D4 receptors. It also inhibits the dopamine transporter (DAT).\n\nThe effects of blue lotus are produced by a group of alkaloids known as the aporphines. This class contains numerous dopamine agonists, a broad range of serotonin antagonists and agonists, and various reuptake inhibitors. Apomorphine, the active metabolite of aporphine, shares a catechol structure similar to that of dopamine.":
    "アポルフィンは主要な活性成分と考えられており、D1受容体とD2受容体の両方に作用するドパミン受容体作動薬です。ヌシフェリンも重要なアルカロイドで、5-HT2A、5-HT、5-HT受容体の拮抗薬として作用すると同時に、D2、D5、5-HT受容体では部分作動薬、5-HTおよびD4受容体では完全作動薬として作用します。また、ドパミントランスポーター（DAT）も阻害します。\n\nブルーロータスの作用は、アポルフィン類として知られる一群のアルカロイドによって生じます。この系統には、多数のドパミン作動薬、幅広いセロトニン拮抗薬と作動薬、さまざまな再取り込み阻害薬が含まれます。アポルフィンの活性代謝物であるアポモルヒネは、ドパミンに似たカテコール構造を持っています。",
    # Botulinum Toxin Type A / A型ボツリヌス毒素
    "Cleaves SNAP25 inside peripheral cholinergic nerve endings, blocking acetylcholine release at the neuromuscular junction.":
    "末梢のコリン作動性神経終末内でSNAP25を切断し、神経筋接合部でのアセチルコリン放出を阻害します。",
    # Chlorprothixene / クロルプロチキセン
    "Dopamine D2 and alpha-adrenergic receptor antagonist (thioxanthene)":
    "ドパミンD2受容体・αアドレナリン受容体拮抗薬（チオキサンテン系）",
    # Chlorprothixene / クロルプロチキセン
    "According to its label, chlorprothixene acts against psychosis by blocking postsynaptic dopamine receptors in the brain and alpha-adrenergic receptors, and it inhibits the release of most hypothalamic and pituitary hormones. It raises prolactin and has antihistamine and antiemetic effects. The label attributes its strong sedation to damping input to the brainstem reticular formation.":
    "添付文書によると、クロルプロチキセンは、脳内のシナプス後ドパミン受容体とαアドレナリン受容体を遮断することで精神病症状に作用し、視床下部と下垂体のほとんどのホルモンの放出を抑制します。プロラクチンを上昇させ、抗ヒスタミン作用と制吐作用も持ちます。添付文書では、強い鎮静作用は脳幹網様体への入力を弱めることによるものとされています。",
    # Clotrimazole / クロトリマゾール
    "Imidazole antifungal; inhibits fungal sterol 14α-demethylase (CYP51), blocking ergosterol synthesis":
    "イミダゾール系抗真菌薬・真菌ステロール14α-脱メチル化酵素（CYP51）阻害によるエルゴステロール合成阻害",
    # Clotrimazole / クロトリマゾール
    "Clotrimazole binds the heme iron of fungal cytochrome P450 sterol 14α-demethylase (CYP51 / Erg11p) with 1:1 stoichiometry, blocking the demethylation of lanosterol to ergosterol. Depleting ergosterol and accumulating methylated sterol intermediates disrupts fungal cell membrane integrity and permeability, causing leakage of intracellular phosphorus compounds and potassium efflux.":
    "クロトリマゾールは、真菌のシトクロムP450であるステロール14α-脱メチル化酵素（CYP51／Erg11p）のヘム鉄に1:1の化学量論比で結合し、ラノステロールからエルゴステロールに至る脱メチル化を阻害します。エルゴステロールの枯渇とメチル化ステロール中間体の蓄積により、真菌の細胞膜の完全性と透過性が損なわれ、細胞内リン化合物の漏出とカリウムの流出が起こります。",
    # Cocoa / カカオ豆
    "The primary psychoactive constituents of cacao are theobromine, caffeine, and phenethylamine. Caffeine and theobromine are metabolized by xanthine oxidase, while phenethylamine is metabolized primarily by monoamine oxidase B.\n\nTheobromine has a half-life of 10 hours; however, more than 16% may remain unmetabolized 48 hours after a single 10 mg/kg ingestion.\n\nFor regular users, a 4–8 week caffeine-free period may be required for tolerance to reset.":
    "カカオの主な精神作用成分は、テオブロミン、カフェイン、フェネチルアミンです。カフェインとテオブロミンはキサンチン酸化酵素によって代謝され、フェネチルアミンは主にモノアミン酸化酵素Bによって代謝されます。\n\nテオブロミンの半減期は10時間ですが、10 mg/kgを1回摂取した48時間後にも、16%以上が代謝されずに残ることがあります。\n\n日常的に使用している人では、耐性がリセットされるまでに、4〜8週間カフェインを断つ期間が必要になることがあります。",
    # Codeine-Guaifenesin
    "Codeine, largely through its metabolite morphine, activates mu-opioid receptors, and guaifenesin thins airway mucus.":
    "コデインは主に代謝物のモルヒネを介してμオピオイド受容体を活性化し、グアイフェネシンは気道粘液を薄めます。",
    # Dextroamphetamine-Amphetamine
    "Releases dopamine and noradrenaline from nerve terminals and blocks their reuptake.":
    "神経終末からドパミンとノルアドレナリンを放出させ、その再取り込みを阻害します。",
    # Dutasteride-Tamsulosin
    "Dutasteride blocks conversion of testosterone to dihydrotestosterone via 5-alpha-reductase inhibition, and tamsulosin blocks prostate alpha-1A receptors, relaxing bladder-neck muscle.":
    "デュタステリドは5α還元酵素を阻害してテストステロンからジヒドロテストステロンへの変換を妨げ、タムスロシンは前立腺のα1A受容体を遮断して膀胱頸部の筋肉を弛緩させます。",
    # Emergency Contraceptive - Levonorgestrel
    "A progestin that delays or blocks ovulation and thickens cervical mucus.":
    "排卵を遅らせるか抑制し、子宮頸管粘液の粘度を高めるプロゲスチンです。",
    # Emergency Contraceptive - Ulipristal
    "A selective progesterone receptor modulator that blocks progesterone receptors, delaying ovulation.":
    "プロゲステロン受容体を遮断し、排卵を遅らせる選択的プロゲステロン受容体調節薬です。",
    # Emtricitabine / エムトリシタビン
    "Emtricitabine is a synthetic analog of cytidine. Cellular enzymes phosphorylate it to emtricitabine 5'-triphosphate, which inhibits HIV-1 reverse transcriptase by competing with the natural substrate deoxycytidine 5'-triphosphate and, once incorporated into new viral DNA, ends the chain. It is a weak inhibitor of human DNA polymerases α, β and ε and of mitochondrial DNA polymerase γ.":
    "エムトリシタビンは、シチジンの合成類似体です。細胞内の酵素によってリン酸化されてエムトリシタビン5'-三リン酸となり、天然の基質であるデオキシシチジン5'-三リン酸と競合してHIV-1逆転写酵素を阻害します。さらに、新たに合成されるウイルスDNAに取り込まれると、DNA鎖の伸長を停止させます。ヒトのDNAポリメラーゼα、β、εおよびミトコンドリアDNAポリメラーゼγに対する阻害作用は弱いです。",
    # Emtricitabine-Tenofovir Alafenamide
    "Emtricitabine, a cytidine analog, is phosphorylated in cells to emtricitabine 5'-triphosphate. Tenofovir alafenamide is hydrolyzed inside cells to tenofovir, which is phosphorylated to tenofovir diphosphate. Both triphosphate-level forms compete with natural nucleotides for HIV-1 reverse transcriptase and end the viral DNA chain once incorporated.":
    "シチジン類似体のエムトリシタビンは、細胞内でリン酸化されてエムトリシタビン5'-三リン酸になります。テノホビル アラフェナミドは細胞内で加水分解されてテノホビルになり、さらにリン酸化されてテノホビル二リン酸になります。三リン酸に相当するこれら2つの活性体は、いずれもHIV-1逆転写酵素をめぐって天然のヌクレオチドと競合し、取り込まれるとウイルスDNA鎖の伸長を停止させます。",
    # Emtricitabine-Tenofovir Disoproxil
    "Emtricitabine, a cytidine analog, and tenofovir, an adenosine monophosphate analog, are phosphorylated inside cells to their active forms, emtricitabine 5'-triphosphate and tenofovir diphosphate. Both compete with natural nucleotides for HIV-1 reverse transcriptase and end the viral DNA chain once incorporated.":
    "シチジン類似体のエムトリシタビンと、アデノシン一リン酸類似体のテノホビルは、細胞内でリン酸化され、それぞれ活性体であるエムトリシタビン5'-三リン酸とテノホビル二リン酸になります。いずれもHIV-1逆転写酵素をめぐって天然のヌクレオチドと競合し、取り込まれるとウイルスDNA鎖の伸長を停止させます。",
    # FOXO4-DRI
    "Senolytic D-retro-inverso peptide that disrupts FOXO4-p53 binding.":
    "FOXO4とp53の結合を妨げる、老化細胞除去作用を持つD-レトロインベルソペプチドです。",
    # FOXO4-DRI
    "FOXO4 DNA-binding-domain fragment synthesized as an all-D, reversed (D-retro-inverso) peptide fused to a TAT cell-penetrating sequence, conferring proteolytic resistance. Disrupts FOXO4-p53 interaction in senescent cells, causing p53 nuclear exclusion and selective apoptosis (senolysis). Renal-clearance concerns; mouse data only.":
    "FOXO4のDNA結合ドメインの断片を、すべてD-アミノ酸かつ逆配列（D-レトロインベルソ）のペプチドとして合成し、TAT細胞膜透過配列と融合したもので、タンパク質分解に対する耐性を持ちます。老化細胞でFOXO4とp53の相互作用を妨げ、p53を核外へ排除して選択的にアポトーシスを引き起こします（セノリシス）。腎クリアランスに関する懸念があり、データはマウスのものしかありません。",
    # Fluticasone-Umeclidinium-Vilanterol
    "Fluticasone activates glucocorticoid receptors reducing airway inflammation, umeclidinium blocks muscarinic receptors, and vilanterol activates beta-2 adrenergic receptors, relaxing airway smooth muscle.":
    "フルチカゾンは糖質コルチコイド受容体を活性化して気道の炎症を抑え、ウメクリジニウムはムスカリン受容体を遮断し、ビランテロールはβ2アドレナリン受容体を活性化して、気道平滑筋を弛緩させます。",
    # Fluticasone-Vilanterol
    "Fluticasone activates glucocorticoid receptors, reducing airway inflammation, and vilanterol activates beta-2 adrenergic receptors, relaxing airway smooth muscle.":
    "フルチカゾンは糖質コルチコイド受容体を活性化して気道の炎症を抑え、ビランテロールはβ2アドレナリン受容体を活性化して気道平滑筋を弛緩させます。",
    # Follistatin 315
    "Activin/myostatin-binding glycoprotein isoform (circulating form).":
    "アクチビン／ミオスタチン結合糖タンパク質のアイソフォーム（循環型）です。",
    # Follistatin 315
    "Follistatin splice isoform lacking the acidic C-terminal tail, predominantly circulating. Binds and neutralizes activin and myostatin (GDF-8), relieving inhibition of muscle growth. Human evidence is from AAV gene therapy, not injected peptide; injectable gray-market form has no human PK.":
    "酸性のC末端テールを持たないフォリスタチンのスプライスアイソフォームで、主に血中を循環します。アクチビンとミオスタチン（GDF-8）に結合して中和し、筋成長の抑制を解除します。ヒトでのエビデンスはAAV遺伝子治療によるもので、注射ペプチドによるものではありません。グレーマーケットで流通する注射剤には、ヒトでの薬物動態データがありません。",
    # Follistatin 344
    "Activin/myostatin-binding glycoprotein isoform (cell-surface form).":
    "アクチビン／ミオスタチン結合糖タンパク質のアイソフォーム（細胞表面型）です。",
    # Follistatin 344
    "Follistatin splice isoform with the acidic C-terminal tail, associating with the cell surface/heparan sulfate. Binds and neutralizes activin and myostatin (GDF-8). Human evidence is from AAV gene therapy, not injected peptide; injectable gray-market form has no human PK.":
    "酸性のC末端テールを持つフォリスタチンのスプライスアイソフォームで、細胞表面やヘパラン硫酸に結合します。アクチビンとミオスタチン（GDF-8）に結合して中和します。ヒトでのエビデンスはAAV遺伝子治療によるもので、注射ペプチドによるものではありません。グレーマーケットで流通する注射剤には、ヒトでの薬物動態データがありません。",
    # Galsulfase
    "Recombinant N-acetylgalactosamine 4-sulfatase taken into lysosomes by mannose-6-phosphate receptors to catabolize dermatan sulfate.":
    "遺伝子組換えN-アセチルガラクトサミン-4-スルファターゼで、マンノース-6-リン酸受容体によってライソゾームに取り込まれ、デルマタン硫酸を分解します。",
    # Glycopyrrolate-Formoterol
    "Glycopyrrolate blocks muscarinic receptors and formoterol activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "グリコピロニウムは気道のムスカリン受容体を遮断し、ホルモテロールは気道のβ2アドレナリン受容体を活性化することで、気道平滑筋を弛緩させます。",
    # Green Tea Extract / 緑茶
    "Catechin Polyphenol Mixture (EGCG); Caffeine Unless Decaffeinated":
    "カテキン系ポリフェノール混合物（EGCG）・カフェイン（カフェイン除去品を除く）",
    # Green Tea Extract / 緑茶
    "Its pharmacology is that of its constituents: catechins, chiefly epigallocatechin gallate (EGCG), and, unless decaffeinated, caffeine. Little EGCG reaches the blood, with a half-life of a few hours; fasting gave over 3.5-fold the peak free EGCG of a dose taken with food. EGCG inhibits COMT in liver extracts, but a high single dose did not inhibit it in 24 volunteers' red cells. Green tea and EGCG-rich extract sharply lower some drugs' blood levels, possibly by blocking the gut transporter OATP1A2. An extract with caffeine raised daily energy use 4% in a one-day chamber study where the same caffeine alone did not; over 12 weeks one changed neither resting energy use nor body composition.":
    "薬理作用は含有成分によるもので、エピガロカテキンガレート（EGCG）を主とするカテキン類と、カフェイン除去品でなければカフェインが関わります。血中に到達するEGCGは少量で、半減期は数時間です。空腹時に摂取すると、遊離型EGCGの最高濃度は食事と一緒に摂取した場合の3.5倍を超えました。EGCGは肝抽出物中のCOMTを阻害しますが、24人のボランティアの赤血球では、高用量を1回摂取しても阻害しませんでした。緑茶とEGCGを豊富に含む抽出物は、一部の薬の血中濃度を大きく低下させます。これは、腸管のトランスポーターOATP1A2の阻害による可能性があります。1日間の代謝チャンバー試験では、カフェインを含む抽出物は1日のエネルギー消費量を4%増加させましたが、同量のカフェイン単独では増加しませんでした。12週間の試験では、カフェインを含む抽出物の一つは安静時エネルギー消費量も体組成も変化させませんでした。",
    # Humanin
    "Mitochondrial-derived peptide; cytoprotective and anti-apoptotic.":
    "ミトコンドリア由来ペプチドで、細胞保護作用と抗アポトーシス作用を持ちます。",
    # Humanin
    "24-aa mitochondrial-derived peptide encoded in the 16S rRNA region. Binds Bax and IGFBP3 to inhibit apoptosis; exerts neuroprotective and metabolic effects. The [Gly14] analog (HNG) is markedly more potent.":
    "16S rRNA領域にコードされる、24アミノ酸のミトコンドリア由来ペプチドです。BaxとIGFBP3に結合してアポトーシスを抑制し、神経保護作用と代謝作用を示します。[Gly14]類似体（HNG）は、効力が著しく高くなっています。",
    # Hyaluronidase / ヒアルロニダーゼ
    "Hydrolyzes hyaluronic acid at the glucosaminidic bond, lowering the viscosity of connective tissue.":
    "ヒアルロン酸のグルコサミニド結合を加水分解し、結合組織の粘性を低下させます。",
    # IGF-1 DES
    "Truncated IGF-1 (DES 1-3): IGF-1R agonist.":
    "短縮型IGF-1（DES 1-3）で、IGF-1R作動薬です。",
    # IGF-1 DES
    "Native IGF-1 lacking its first three N-terminal residues (Gly-Pro-Glu), giving ~10× lower IGF-binding-protein affinity and short, potent, localized action at IGF-1R.":
    "天然型IGF-1からN末端の最初の3残基（Gly-Pro-Glu）を欠くもので、IGF結合タンパク質への親和性は約10分の1です。IGF-1Rに対して短時間、強力かつ局所的に作用します。",
    # Ipratropium-Albuterol
    "Ipratropium blocks muscarinic receptors and albuterol activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "イプラトロピウムは気道のムスカリン受容体を遮断し、サルブタモールは気道のβ2アドレナリン受容体を活性化することで、気道平滑筋を弛緩させます。",
    # JYI-73
    "Benzodiazepines produce their effects by binding to the benzodiazepine receptor site and acting on the receptor to amplify the efficiency and effects of the neurotransmitter gamma-aminobutyric acid (GABA). Because this site is the most abundant inhibitory receptor system in the brain, its modulation produces flubromazolam's sedative effects on the nervous system. The anticonvulsant properties of benzodiazepines may be partly or wholly due to binding at voltage-dependent sodium channels rather than at benzodiazepine receptors.\n\nLife-threatening adverse reactions have been observed at doses of flubromazolam as low as 3 mg.":
    "ベンゾジアゼピン系薬は、ベンゾジアゼピン受容体部位に結合して受容体に作用し、神経伝達物質γ-アミノ酪酸（GABA）の効率と作用を増強することで効果を発揮します。この部位は脳内で最も豊富な抑制性受容体系であるため、その調節によって、神経系に対するフルブロマゾラムの鎮静作用が生じます。ベンゾジアゼピン系薬の抗けいれん作用は、その一部または全部が、ベンゾジアゼピン受容体ではなく電位依存性ナトリウムチャネルへの結合による可能性があります。\n\nフルブロマゾラムでは、わずか3 mgの用量でも生命を脅かす有害反応が観察されています。",
    # KPV
    "PepT1-Transported Anti-Inflammatory Tripeptide":
    "PepT1により輸送される抗炎症トリペプチド",
    # KPV
    "Taken up into intestinal epithelial and immune cells by the PepT1 transporter, where it inhibits NF-κB and MAP kinase inflammatory signaling (cell and mouse data). Its anti-colitis effect persists in MC1R-deficient mice, so it does not depend solely on the melanocortin-1 receptor that its parent hormone acts on.":
    "PepT1トランスポーターによって腸管上皮細胞と免疫細胞に取り込まれ、細胞内でNF-κBとMAPキナーゼの炎症シグナルを抑制します（細胞とマウスのデータ）。大腸炎を抑える作用はMC1R欠損マウスでも維持されるため、元となるホルモンが作用するメラノコルチン1受容体だけに依存するものではありません。",
    # Kratom
    "The primary alkaloid mitragynine acts as a partial agonist at μ-opioid receptors (MOR), producing dose-dependent analgesic and euphoric effects. At lower doses, stimulant-like effects are attributed to α2-adrenergic agonism and 5-HT2A antagonism. The metabolite 7-hydroxymitragynine has substantially higher MOR potency. Unlike classical opioids, mitragynine also acts as a κ-opioid receptor antagonist.":
    "主要アルカロイドのミトラギニンは、μオピオイド受容体（MOR）の部分作動薬として作用し、用量依存的な鎮痛作用と多幸感をもたらします。低用量での中枢神経刺激薬様の作用は、α2アドレナリン受容体作動作用と5-HT2A受容体拮抗作用によるものとされています。代謝物の7-ヒドロキシミトラギニンは、MORに対する効力が大幅に高くなっています。古典的オピオイドとは異なり、ミトラギニンはκオピオイド受容体拮抗薬としても作用します。",
    # L-Arginine / L－アルギニン
    "Nitric Oxide Synthase Substrate; Urea Cycle Amino Acid":
    "一酸化窒素合成酵素の基質・尿素回路のアミノ酸",
    # L-Arginine / L－アルギニン
    "L-arginine is the amino acid that nitric oxide synthase converts into nitric oxide and citrulline. Taken by mouth, much of it is broken down by arginase in the gut wall and liver before it reaches the circulation. Its normal plasma level is already about 25 times the Michaelis constant of purified endothelial nitric oxide synthase; that supplements have still improved vascular function in some patients, the \"L-arginine paradox\", may be explained by raised ADMA, the body's own inhibitor of the enzyme. In healthy men, 6 g of the hydrochloride by mouth did not significantly change blood pressure or urinary nitrate, while 30 g by vein lowered blood pressure in step with plasma arginine.":
    "L-アルギニンは、一酸化窒素合成酵素によって一酸化窒素とシトルリンに変換されるアミノ酸です。経口で摂取すると、その多くは循環血中に到達する前に、腸壁と肝臓のアルギナーゼによって分解されます。通常の血漿中濃度の時点で、精製された内皮型一酸化窒素合成酵素のミカエリス定数の約25倍に達しています。それでもサプリメントによって一部の患者の血管機能が改善したことは「L-アルギニンパラドックス」と呼ばれ、この酵素に対する体内の阻害物質であるADMAの上昇によって説明できる可能性があります。健康な男性では、塩酸塩6 gの経口摂取で血圧や尿中硝酸塩に有意な変化はみられませんでしたが、30 gの静脈内投与では、血漿アルギニンの上昇に応じて血圧が低下しました。",
    # L-Citrulline / シトルリン
    "Arginine Precursor; Nitric Oxide Cycle Intermediate":
    "アルギニン前駆体・一酸化窒素回路の中間体",
    # L-Citrulline / シトルリン
    "L-citrulline is an amino acid the body makes, mainly in the small intestine, and turns into arginine in two enzymatic steps, mainly in the kidney; nitric oxide synthase gives it back when it makes nitric oxide from arginine. Much of oral arginine is broken down in the gut wall and liver, while oral citrulline passes through: in healthy volunteers selected for high plasma ADMA, 0.75 g twice daily raised plasma arginine about as much as twice that dose of arginine, and 3 g twice daily also raised urinary nitrate and cGMP, markers of nitric oxide production, without improving flow-mediated dilation after one week. Its route through the organs was mapped in rats.":
    "L-シトルリンは、体内では主に小腸で作られるアミノ酸で、主に腎臓で2段階の酵素反応を経てアルギニンに変換されます。一酸化窒素合成酵素がアルギニンから一酸化窒素を作る際には、再びシトルリンが生じます。経口摂取したアルギニンの多くは腸壁と肝臓で分解されますが、経口摂取したシトルリンはそのまま通過します。血漿ADMAが高いことを基準に選ばれた健康なボランティアでは、0.75 gを1日2回摂取すると、血漿アルギニンが、その2倍の用量のアルギニンを摂取した場合とほぼ同程度に上昇しました。3 gを1日2回摂取した場合は、一酸化窒素産生の指標である尿中の硝酸塩とcGMPも上昇しましたが、1週間後の血流依存性血管拡張反応は改善しませんでした。臓器間の移動経路は、ラットで明らかにされたものです。",
    # Lemon Balm
    "GABA Transaminase Inhibition by Rosmarinic Acid (In Vitro)":
    "ロスマリン酸によるGABAトランスアミナーゼ阻害（in vitro）",
    # Lemon Balm
    "In vitro, a methanol extract of lemon balm leaf inhibited rat brain GABA transaminase, the enzyme that breaks GABA down; rosmarinic acid, about 1.5% of the dry leaf, accounted for most of the activity, with ursolic and oleanolic acids also active. Whether this happens after oral use is not known. Some leaf samples also displace ligands from human cortical nicotinic and muscarinic receptors, but the standardized extract that raised calmness in volunteers binds there only weakly, so cholinergic binding is unlikely to explain that effect.":
    "in vitroでは、レモンバームの葉のメタノール抽出物が、GABAを分解する酵素であるラット脳のGABAトランスアミナーゼを阻害しました。活性の大部分は乾燥葉の約1.5%を占めるロスマリン酸によるもので、ウルソール酸とオレアノール酸にも活性がありました。経口摂取後にも同じことが起こるかどうかはわかっていません。一部の葉の試料は、ヒト大脳皮質のニコチン受容体とムスカリン受容体からもリガンドを置換します。しかし、ボランティアの落ち着きを高めた標準化抽出物は、これらの受容体に弱くしか結合しないため、コリン作動性受容体への結合がその作用を説明する可能性は低いと考えられます。",
    # Lumateperone
    "5-HT2A-Preferring Antagonist with Weaker D2 and SERT Binding":
    "5-HT2A受容体優先的拮抗薬（D2受容体・SERTへの結合はより弱い）",
    # Lumateperone
    "Lumateperone is a potent 5-HT2A antagonist with sixty-fold weaker affinity for dopamine D2, moderate affinity for D1 and the serotonin transporter, and little at histamine H1 or muscarinic receptors. At D2 it blocks dopamine in cell assays; in rodents it blocked postsynaptic receptors but acted as a partial agonist at presynaptic ones. The FDA's 2019 review and first label accepted only the antagonism; in 2025, after a new animal study, the FDA accepted the presynaptic partial agonism and the label changed. Its N-desmethyl metabolite binds 5-HT2A and D2 much like the parent; the reduced-ketone metabolite, which circulates at several times the parent's level, binds 5-HT2A far more weakly.":
    "ルマテペロンは強力な5-HT2A受容体拮抗薬です。ドパミンD2受容体への親和性はその60分の1で、D1受容体とセロトニントランスポーターには中程度の親和性を示し、ヒスタミンH1受容体やムスカリン受容体にはほとんど親和性がありません。D2受容体では、細胞を用いた試験でドパミンを遮断します。げっ歯類では、シナプス後受容体を遮断する一方、シナプス前受容体では部分作動薬として作用しました。FDAによる2019年の審査と最初の添付文書では、拮抗作用のみが認められていました。2025年、新たな動物試験を受けてFDAはシナプス前部分作動作用を認め、添付文書が変更されました。N-デスメチル代謝物は、5-HT2A受容体とD2受容体に親化合物とほぼ同じように結合します。親化合物の数倍の濃度で循環するケトン還元代謝物は、5-HT2A受容体への結合がはるかに弱いです。",
    # MMDA / 3-メトキシ-4,5-メチレンジオキシアンフェタミン
    "MMDA likely acts as a releasing agent and reuptake inhibitor of the key monoamine neurotransmitters serotonin, dopamine, and norepinephrine.\n\nIt has also been proposed to act as a 5-HT2A receptor agonist. However, the precise mechanism by which it produces its psychedelic and hallucinogenic effects is not yet fully understood.\n\nAlexander Shulgin noted that MMDA is responsible for some of the effects of myristicin.":
    "MMDAは、主要なモノアミン神経伝達物質であるセロトニン、ドパミン、ノルアドレナリンの放出薬および再取り込み阻害薬として作用する可能性が高いです。\n\n5-HT2A受容体作動薬として作用することも提唱されています。ただし、サイケデリック作用や幻覚作用をもたらす正確な機序は、まだ完全には解明されていません。\n\nアレクサンダー・シュルギンは、ミリスチシンの作用の一部はMMDAによるものだと述べています。",
    # MXPr / メトキシプロパミン
    "Very little is known about the pharmacology of this substance. As an arylcyclohexylamine, however, it can reasonably be assumed to act as an NMDA receptor antagonist. NMDA receptors allow electrical signals to pass between neurons in the brain and spinal cord; for a signal to pass, the receptor must remain open. Dissociatives act by blocking NMDA receptors and forcing them closed. This disconnection of neurons results in loss of sensation, difficulty moving, and ultimately an experience analogous to the well-known \"K-hole.\"":
    "この物質の薬理については、ほとんどわかっていません。ただし、アリールシクロヘキシルアミン系であることから、NMDA受容体拮抗薬として作用すると考えるのが妥当です。NMDA受容体は、脳と脊髄のニューロン間で電気信号が伝わるようにしており、信号が通過するには受容体が開いたままでいる必要があります。解離性物質は、NMDA受容体を遮断して強制的に閉じることで作用します。こうしてニューロン間のつながりが断たれることで、感覚の喪失、動きにくさが生じ、最終的にはよく知られた「Kホール」に似た体験に至ります。",
    # Methoxyflurane
    "Volatile Halogenated Ether Analgesic & General Anesthetic; GABA-A / Glycine Positive Allosteric Modulator":
    "揮発性ハロゲン化エーテル系鎮痛薬・全身麻酔薬、GABA-A／グリシン受容体陽性アロステリック調節薬",
    # Methoxyflurane
    "Methoxyflurane is a volatile fluorinated ether that potentiates inhibitory GABA-A and glycine receptors and inhibits excitatory ion channels in the central nervous system. At sub-anesthetic inhaled concentrations (3 mL handheld inhaler), it produces rapid somatic analgesia with minimal hemodynamic depression; hepatic CYP-mediated O-demethylation releases inorganic fluoride ions.":
    "メトキシフルランは揮発性のフッ素化エーテルで、抑制性のGABA-A受容体とグリシン受容体を増強し、中枢神経系の興奮性イオンチャネルを阻害します。麻酔濃度を下回る吸入濃度（3 mLの携帯型吸入器）では、血行動態の抑制を最小限に抑えながら、速やかな体性痛の鎮痛をもたらします。肝臓のCYPによるO-脱メチル化により、無機フッ化物イオンが遊離します。",
    # Mexedrone
    "4-MMC-MeO acts as a releasing agent for serotonin and as a reuptake inhibitor of the monoamine neurotransmitters serotonin, dopamine, and norepinephrine. Despite its structural similarity to 4-MMC, it lacks the dopamine- and norepinephrine-releasing properties of the parent compound, and its reuptake inhibition and serotonin-releasing activity are approximately 10–20-fold weaker.\n\nThis elevation of neurotransmitter levels can account for the cognitive euphoria and the stimulant effects noted in anecdotal reports. Its serotonergic activity without significant dopaminergic or noradrenergic activity is analogous to MDAI, which is consistent with numerous user reports describing 4-MMC-MeO as sedating rather than stimulating.\n\nBecause its potency relative to 4-MMC is substantially lower (approximately 1/7 to 1/20 across different monoamine transporters), considerably higher doses are typically required to produce noticeable effects.":
    "4-MMC-MeOは、セロトニンの放出薬として、またモノアミン神経伝達物質であるセロトニン、ドパミン、ノルアドレナリンの再取り込み阻害薬として作用します。4-MMCと構造が類似しているにもかかわらず、親化合物が持つドパミンとノルアドレナリンの放出作用はなく、再取り込み阻害作用とセロトニン放出作用は約10〜20分の1です。\n\nこうした神経伝達物質濃度の上昇により、体験報告にみられる認知的な多幸感と中枢神経刺激作用を説明できます。顕著なドパミン作動性やノルアドレナリン作動性の活性を伴わないセロトニン作動性の活性はMDAIに似ており、4-MMC-MeOを刺激的というより鎮静的だとする多くの使用者の報告とも一致します。\n\n4-MMCと比べて効力が大幅に低い（各モノアミントランスポーターで約1/7〜1/20）ため、はっきりした作用を得るには、通常かなり高い用量が必要です。",
    # Mometasone-Formoterol
    "Mometasone activates glucocorticoid receptors, reducing airway inflammation, and formoterol activates beta-2 adrenergic receptors, relaxing airway smooth muscle.":
    "モメタゾンは糖質コルチコイド受容体を活性化して気道の炎症を抑え、ホルモテロールはβ2アドレナリン受容体を活性化して気道平滑筋を弛緩させます。",
    # Morning Glory
    "Lysergamide and/or isolysergamide (its epimer) are commonly cited as the primary sources of psychedelic activity. This theory remains contested, however, as anecdotal reports suggest that synthetic LSA and iso-LSA produce only mildly psychedelic effects; for a summary of human trials, see the section on Ergine below, and for further discussion see chapters 17 and entry 26 of TiHKAL: The Continuation.":
    "リゼルグ酸アミドと、そのエピマーであるイソリゼルグ酸アミドの一方または両方が、サイケデリック活性の主な源としてよく挙げられます。ただし、合成されたLSAとiso-LSAは軽度のサイケデリック作用しか示さないという体験報告があり、この説には異論があります。ヒトでの試験の概要は後述のエルギンの項を、さらに詳しい考察は『TiHKAL: The Continuation』の第17章と項目26を参照してください。",
    # N-Methyl-Cyclazodone
    "N-methyl cyclazodone is an N,N-methylcyclopropyl derivative of pemoline, with approximately 4- to 6-fold greater potency. Pemoline is believed to have dopaminergic activity, although its precise mechanism has not been fully established. Pemoline has very low affinity for norepinephrine receptors, resulting in relatively mild sympathomimetic side effects (although increased dopamine release is thought to secondarily drive increased norepinephrine release, producing sympathomimetic effects).":
    "N-メチルシクラゾドンはペモリンのN,N-メチルシクロプロピル誘導体で、効力は約4〜6倍です。ペモリンはドパミン作動性の活性を持つと考えられていますが、正確な作用機序は完全には確立されていません。ペモリンはノルアドレナリン受容体への親和性が非常に低いため、交感神経様の副作用は比較的軽度です（ただし、ドパミン放出の増加が二次的にノルアドレナリン放出の増加を引き起こし、交感神経様作用をもたらすと考えられています）。",
    # NB-5-MeO-DALT
    "N1-Boc thermolabile prodrug of 5-MeO-DALT; inactive until pyrolysis (~150–200°C) or acid conditions cleave the Boc group, releasing the 5-HT1A/2A agonist 5-MeO-DALT.":
    "N1位がBoc化された、熱に不安定な5-MeO-DALTのプロドラッグです。熱分解（約150〜200°C）または酸性条件でBoc基が切断され、5-HT1A／2A受容体作動薬である5-MeO-DALTが放出されるまでは不活性です。",
    # NB-5-MeO-DALT
    "'NB-' prefix denotes N1-tert-butoxycarbonyl (NOT N-benzyl as sometimes assumed). Boc group cleaves at high temperature (pyrolysis/smoking route) or under acid conditions. Parent 5-MeO-DALT: 5-HT1A and 5-HT2A agonist with rapid onset and short duration. Delivered parent dose from the Boc compound is unpredictable. No validated dosing for the Boc form itself.":
    "接頭辞「NB-」はN1-tert-ブトキシカルボニルを意味します（ときに誤解されるN-ベンジルではありません）。Boc基は、高温（熱分解・喫煙による使用）または酸性条件で切断されます。親化合物の5-MeO-DALTは5-HT1Aおよび5-HT2A受容体作動薬で、効き始めが速く、持続時間は短いです。Boc化合物から放出される親化合物の量は予測できません。Boc体そのものについて、検証された用量はありません。",
    # NB-5-MeO-MiPT
    "N1-Boc thermolabile prodrug of 5-MeO-MiPT ('moxy'); inactive until Boc cleavage releases the potent 5-HT1A/2A agonist.":
    "N1位がBoc化された、熱に不安定な5-MeO-MiPT（「moxy」）のプロドラッグです。Boc基が切断されて、強力な5-HT1A／2A受容体作動薬が放出されるまでは不活性です。",
    # NB-5-MeO-MiPT
    "'NB-' prefix denotes N1-tert-butoxycarbonyl (NOT N-benzyl). Parent 5-MeO-MiPT is a 5-HT1A and 5-HT2A agonist with moderate duration, metabolized by CYP2D6. Delivered parent dose from the Boc form is unpredictable. No validated dosing exists for the Boc compound.":
    "接頭辞「NB-」はN1-tert-ブトキシカルボニルを意味します（N-ベンジルではありません）。親化合物の5-MeO-MiPTは5-HT1Aおよび5-HT2A受容体作動薬で、持続時間は中程度、CYP2D6によって代謝されます。Boc体から放出される親化合物の量は予測できません。Boc化合物について、検証された用量はありません。",
    # NMH
    "Due to the scarcity of research on this substance, discussion of its pharmacology is largely based on its chemical structure and its subjective similarity to other cathinone-class substances such as alpha-methylaminopentiophenone. NMH likely acts as both a dopamine and norepinephrine reuptake inhibitor, causing dopamine and norepinephrine to accumulate in the brain and producing effects such as stimulation and physical euphoria.\n\nCompared to alpha-methylaminopentiophenone and ethyl-hexedrone, NMH has lower potency, which is relatively straightforward to explain. It bears a larger non-polar side chain than alpha-methylaminopentiophenone, while ethyl-hexedrone carries an ethyl rather than a methyl group, producing a notable shift in electronegativity.":
    "この物質に関する研究は乏しいため、薬理についての考察は主に、化学構造と、α-メチルアミノペンチオフェノンなど他のカチノン系物質との主観的な類似性に基づいています。NMHはドパミンとノルアドレナリンの両方の再取り込み阻害薬として作用する可能性が高く、脳内にドパミンとノルアドレナリンを蓄積させ、覚醒や身体的な多幸感などの作用をもたらします。\n\nNMHの効力は、α-メチルアミノペンチオフェノンやN-エチルヘキセドロンと比べて低く、その理由は比較的簡単に説明できます。NMHはα-メチルアミノペンチオフェノンよりも大きな非極性側鎖を持ちます。一方、N-エチルヘキセドロンはメチル基ではなくエチル基を持ち、これが電気陰性度の顕著な変化をもたらします。",
    # PCP / フェンサイクリジン
    "Non-Competitive NMDA Antagonist and Dopamine Reuptake Inhibitor":
    "非競合的NMDA受容体拮抗薬・ドパミン再取り込み阻害薬",
    # PCP / フェンサイクリジン
    "Blocks NMDA glutamate receptors as a non-competitive (open-channel) antagonist. Also raises synaptic dopamine (largely through indirect/allosteric effects on monoamine transport rather than high-affinity direct DAT blockade), which distinguishes it from other dissociatives and contributes to its stimulant properties and higher psychosis risk. Also interacts with sigma receptors, nicotinic receptors, and voltage-gated sodium channels.":
    "非競合的（開口チャネル）拮抗薬としてNMDA型グルタミン酸受容体を遮断します。また、シナプス内のドパミンも増加させます。これは高親和性の直接的なDAT阻害よりも、主にモノアミン輸送への間接的・アロステリックな作用によるものです。この点が他の解離性物質との違いであり、中枢神経刺激作用と、より高い精神病リスクに寄与します。σ受容体、ニコチン受容体、電位依存性ナトリウムチャネルとも相互作用します。",
    # PE-22-28
    "TREK-1 (K2P) potassium channel blocker; fast antidepressant candidate.":
    "TREK-1（K2P）カリウムチャネル遮断薬で、即効性抗うつ薬の候補です。",
    # PE-22-28
    "Seven-residue fragment derived from spadin (sortilin/neurotensin-receptor-3 propeptide). Inhibits the TREK-1 background potassium channel, producing fast antidepressant-like and neurogenic effects in preclinical models.":
    "スパジン（ソルチリン／ニューロテンシン受容体3のプロペプチド）に由来する7残基の断片です。背景カリウムチャネルであるTREK-1を阻害し、前臨床モデルで即効性の抗うつ様作用と神経新生作用を示します。",
    # PGPIPN
    "Casein-derived immunomodulatory hexapeptide.":
    "カゼイン由来の免疫調節ヘキサペプチドです。",
    # PGPIPN
    "Bovine β-casein-derived hexapeptide (Pro-Gly-Pro-Ile-Pro-Asn) reported to have immunomodulatory and anti-inflammatory/antitumor activity in preclinical studies.":
    "ウシβ-カゼイン由来のヘキサペプチド（Pro-Gly-Pro-Ile-Pro-Asn）で、前臨床研究において免疫調節活性と抗炎症／抗腫瘍活性を持つと報告されています。",
    # PNC-27
    "Membrane-disrupting anticancer peptide; p53(12-26) MDM2-binding domain plus penetratin leader.":
    "膜を破壊する抗がんペプチドで、p53（12-26）のMDM2結合ドメインとペネトラチンのリーダー配列からなります。",
    # PNC-27
    "Fuses the p53 residues 12-26 (HDM-2/MDM2-binding domain) to a penetratin membrane-leader sequence. Selectively forms transmembrane pores in cancer cells that present HDM-2 at the membrane, causing necrosis while sparing normal cells. No human data.":
    "p53の残基12-26（HDM-2／MDM2結合ドメイン）を、ペネトラチンの膜リーダー配列に融合したものです。細胞膜にHDM-2を提示しているがん細胞に選択的に膜貫通孔を形成し、正常細胞を傷つけずに壊死を引き起こします。ヒトでのデータはありません。",
    # Passionflower
    "GABA-System Binding by Whole Extract (In Vitro)":
    "抽出物全体によるGABA系への結合（in vitro）",
    # Passionflower
    "In rat brain membranes, a passionflower dry extract displaced ligands from the GABA-A agonist site and from GABA-B receptors, inhibited GABA uptake into synaptosomes and acted as a GABA-B antagonist in a GTPγS assay, while the benzodiazepine and ethanol sites of GABA-A were essentially unaffected. Applied to hippocampal slices, extract evoked GABA-A currents directly, but those came from GABA contained in the extract itself and disappeared once its amino acids were removed. How these findings relate to effects after a person swallows passionflower has not been established.":
    "ラットの脳膜を用いた実験では、パッションフラワーの乾燥抽出物は、GABA-A受容体の作動薬結合部位とGABA-B受容体からリガンドを置換し、シナプトソームへのGABA取り込みを阻害し、GTPγS試験でGABA-B受容体拮抗薬として作用しました。一方、GABA-A受容体のベンゾジアゼピン結合部位とエタノール結合部位には、ほとんど影響しませんでした。海馬スライスに抽出物を加えるとGABA-A電流が直接生じましたが、これは抽出物自体に含まれるGABAによるもので、アミノ酸を除去すると消失しました。これらの知見が、人がパッションフラワーを経口摂取した後の作用とどう関係するかは確立されていません。",
    # Promethazine-Codeine
    "Codeine, largely through its metabolite morphine, activates mu-opioid receptors, and promethazine blocks histamine H1 receptors.":
    "コデインは主に代謝物のモルヒネを介してμオピオイド受容体を活性化し、プロメタジンはヒスタミンH1受容体を遮断します。",
    # Psyllium
    "Absorbs water in the intestine as a soluble fiber, softening and bulking the stool.":
    "水溶性食物繊維として腸内で水分を吸収し、便を軟らかくしてかさを増やします。",
    # RAD-150
    "Presumed AR agonist prodrug: benzoate ester hydrolysis releases RAD-140-like moiety.":
    "アンドロゲン受容体（AR）作動薬のプロドラッグと推定され、安息香酸エステルの加水分解によりRAD-140様の構造が放出されると考えられています。",
    # RAD-150
    "Nonsteroidal SARM; benzoate ester prodrug of a RAD-140 structural analog. Carboxylesterase hydrolysis presumed to yield active AR-agonist metabolite. No published receptor binding data for RAD-150 itself. Distinct molecule from RAD-140 (CAS 1208070-53-4 vs 1182367-47-0).":
    "非ステロイド性SARMで、RAD-140の構造類似体を安息香酸エステル化したプロドラッグです。カルボキシルエステラーゼによる加水分解で、AR作動薬として活性を持つ代謝物が生じると推定されています。RAD-150自体の受容体結合データは公表されていません。RAD-140とは別の分子です（CAS番号はそれぞれ1208070-53-4と1182367-47-0）。",
    # SR-9011
    "REV-ERBα/β agonist; represses Bmal1/Clock gene expression to alter circadian rhythms and metabolic gene programs.":
    "REV-ERBα／β作動薬で、Bmal1／Clock遺伝子の発現を抑制し、概日リズムと代謝関連の遺伝子プログラムを変化させます。",
    # SR-9011
    "Nuclear receptor REV-ERB (NR1D1/NR1D2) dual agonist. Represses clock gene Bmal1 expression; upregulates fatty acid oxidation genes; reduces inflammatory gene expression. Better oral bioavailability than SR9009. Human PK not established; half-life is preclinical only.":
    "核内受容体REV-ERB（NR1D1／NR1D2）の二重作動薬です。時計遺伝子Bmal1の発現を抑制し、脂肪酸酸化に関わる遺伝子の発現を高め、炎症性遺伝子の発現を低下させます。経口バイオアベイラビリティはSR9009より良好です。ヒトでの薬物動態は確立されておらず、半減期は前臨床データのみです。",
    # Saffron
    "Botanical Extract (Crocin, Safranal, Crocetin); Monoaminergic & Antioxidant Modulator":
    "植物抽出物（クロシン、サフラナール、クロセチン）・モノアミン系および抗酸化調節薬",
    # Saffron
    "Saffron stigma extracts contain water-soluble apocarotenoids (crocins and crocetin) and the volatile monoterpene aldehyde safranal. Preclinical models suggest weak modulation of serotonin, dopamine, and norepinephrine reuptake alongside NMDA and GABA-A activity and anti-inflammatory antioxidant signaling.":
    "サフランの柱頭の抽出物には、水溶性のアポカロテノイド（クロシン類とクロセチン）と、揮発性のモノテルペンアルデヒドであるサフラナールが含まれます。前臨床モデルでは、NMDA受容体とGABA-A受容体への活性、抗炎症・抗酸化シグナルに加え、セロトニン、ドパミン、ノルアドレナリンの再取り込みを弱く調節することが示唆されています。",
    # Sebelipase Alfa / セベリパーゼ アルファ
    "Recombinant lysosomal acid lipase that breaks down lysosomal cholesteryl esters and triglycerides.":
    "遺伝子組換えライソゾーム酸性リパーゼで、ライソゾーム内のコレステリルエステルとトリグリセリドを分解します。",
    # Senna-Docusate
    "Senna stimulates colon muscle contractions, and docusate softens stool by drawing in water and fat.":
    "センナは大腸の筋肉の収縮を刺激し、ドクサートは水分と脂肪を引き込んで便を軟らかくします。",
    # Sinecatechins
    "The mode of action of Veregen ® involved in the clearance of genital and perianal warts is unknown. In vitro, sinecatechins had anti-oxidative activity; the clinical significance of this finding is unknown.":
    "性器および肛門周囲の疣贅の消失に関わるVeregen ®の作用機序は不明です。in vitroではシネカテキンに抗酸化活性がみられましたが、この知見の臨床的意義は不明です。",
    # Technetium Tc-99M Sestamibi / セスタミビ
    "Cationic technetium complex retained within myocardial mitochondria through electrostatic interactions.":
    "陽イオン性のテクネチウム錯体で、静電的相互作用によって心筋のミトコンドリア内に保持されます。",
    # Thymosin alpha-1
    "Thymic immunomodulatory peptide; promotes T-cell maturation and Th1 responses.":
    "胸腺由来の免疫調節ペプチドで、T細胞の成熟とTh1応答を促進します。",
    # Thymosin alpha-1
    "N-acetylated 28-aa thymic peptide that modulates T-cell maturation, increases Th1 cytokine output (IL-2, IFN), and enhances dendritic-cell and NK function.":
    "N-アセチル化された28アミノ酸の胸腺ペプチドです。T細胞の成熟を調節し、Th1サイトカイン（IL-2、IFN）の産生を増やし、樹状細胞とNK細胞の機能を高めます。",
    # Tofisopam / トフィソパム
    "Phosphodiesterase inhibitor (PDE4, PDE10, PDE3, PDE2)":
    "ホスホジエステラーゼ阻害薬（PDE4、PDE10、PDE3、PDE2）",
    # Tofisopam / トフィソパム
    "Tofisopam's anxiolytic mechanism is not established. It does not bind the benzodiazepine site of the GABA-A receptor. Tested against ten human recombinant phosphodiesterases, it inhibited PDE4A most strongly, then PDE10A, PDE3A and PDE2A, weakly inhibited PDE1 and PDE5, and left PDE6, PDE8, PDE9 and PDE11 unaffected.":
    "トフィソパムの抗不安作用の機序は確立されていません。GABA-A受容体のベンゾジアゼピン結合部位には結合しません。10種類のヒト遺伝子組換えホスホジエステラーゼで調べたところ、PDE4Aを最も強く阻害し、次いでPDE10A、PDE3A、PDE2Aを阻害しました。PDE1とPDE5への阻害は弱く、PDE6、PDE8、PDE9、PDE11には影響しませんでした。",
    # Tramadol-Acetaminophen
    "Tramadol activates mu-opioid receptors and blocks serotonin and norepinephrine reuptake, and acetaminophen reduces prostaglandin synthesis in the brain.":
    "トラマドールはμオピオイド受容体を活性化するとともにセロトニンとノルアドレナリンの再取り込みを阻害し、アセトアミノフェンは脳内のプロスタグランジン合成を抑制します。",
    # Triamterene-Hydrochlorothiazide
    "Triamterene blocks epithelial sodium channels in the kidney's collecting duct, and hydrochlorothiazide inhibits the sodium-chloride cotransporter in the distal tubule.":
    "トリアムテレンは腎臓の集合管にある上皮性ナトリウムチャネルを遮断し、ヒドロクロロチアジドは遠位尿細管のナトリウム・塩化物共輸送体を阻害します。",
    # Umeclidinium-Vilanterol
    "Umeclidinium blocks muscarinic receptors and vilanterol activates beta-2 adrenergic receptors in the airways, relaxing airway smooth muscle.":
    "ウメクリジニウムは気道のムスカリン受容体を遮断し、ビランテロールは気道のβ2アドレナリン受容体を活性化することで、気道平滑筋を弛緩させます。",
    # Valerian
    "Valerenic Acid: β2/β3-Selective GABA-A Modulator":
    "バレレン酸：β2／β3選択的GABA-A受容体調節薬",
    # Valerian
    "Valerian's best-characterized constituent, valerenic acid, enhances GABA-A receptor currents only when the receptor carries a β2 or β3 subunit, through a site flumazenil does not block (most likely the loreclezole pocket), and inhibits them at high concentrations. It binds rat brain membranes with nanomolar affinity, and its anxiolytic-like effect in mice disappears when the β3 subunit carries the N265M point mutation, while diazepam's remains. Which constituents account for the effects of whole valerian preparations in people has not been established.":
    "セイヨウカノコソウの成分のうち最もよく研究されているバレレン酸は、GABA-A受容体がβ2またはβ3サブユニットを含む場合にのみ、その電流を増強します。この作用は、フルマゼニルでは遮断されない部位（ロレクレゾール結合ポケットである可能性が最も高い）を介したもので、高濃度では逆に電流を抑制します。ラットの脳膜にはナノモルレベルの親和性で結合します。マウスでの抗不安様作用は、β3サブユニットにN265M点変異があると消失しますが、ジアゼパムの作用は維持されます。セイヨウカノコソウ製剤全体が人に及ぼす作用を、どの成分が担っているのかは確立されていません。",
    # bk-BZP
    "1-Benzoylpiperazine is a piperazine (benzoylpiperazine), not a cathinone. Despite the 'bk' (beta-keto) prefix, it lacks the beta-keto moiety characteristic of cathinones. Only rodent pharmacology available; no human receptor binding data confirmed.":
    "1-ベンゾイルピペラジンはピペラジン系（ベンゾイルピペラジン）であり、カチノンではありません。接頭辞「bk」（β-ケト）が付いていますが、カチノンに特徴的なβ-ケト構造を持ちません。薬理データはげっ歯類のものしかなく、ヒト受容体への結合データは確認されていません。",
    # 分類 Stimulant
    "Central Nervous System Stimulant":
    "中枢神経刺激薬",
    # 分類 Stimulant
    "Increases central nervous system activity by enhancing monoamine neurotransmission, typically through increased release or reduced reuptake of dopamine and/or norepinephrine. The specific mechanism varies by substance class (releasing agents, reuptake inhibitors, or receptor agonists). Effects include increased alertness, attention, and energy.":
    "モノアミン神経伝達を高めることで、中枢神経系の活動を亢進させます。通常は、ドパミンとノルアドレナリンの一方または両方の放出増加、あるいは再取り込みの減少によります。具体的な機序は物質の系統（放出薬、再取り込み阻害薬、受容体作動薬）によって異なります。作用には、覚醒度、注意力、活力の向上などがあります。",
    # 分類 Opioid
    "μ-Opioid Receptor Ligand":
    "μオピオイド受容体リガンド",
    # 分類 Opioid
    "Acts at μ-opioid receptors (MOR), G-protein coupled receptors distributed throughout the central and peripheral nervous system. MOR activation inhibits adenylyl cyclase, opens inwardly rectifying potassium channels, and closes voltage-gated calcium channels, reducing neuronal excitability and neurotransmitter release. The result is analgesia, euphoria, respiratory depression, and slowed gastrointestinal transit. How far this particular compound activates the receptor, and whether it also engages κ or δ, is not characterized here; the receptor panel below carries whatever has been measured for it.":
    "中枢神経系と末梢神経系に広く分布するGタンパク質共役受容体である、μオピオイド受容体（MOR）に作用します。MORが活性化すると、アデニル酸シクラーゼが阻害され、内向き整流性カリウムチャネルが開き、電位依存性カルシウムチャネルが閉じることで、神経細胞の興奮性と神経伝達物質の放出が低下します。その結果、鎮痛、多幸感、呼吸抑制、消化管通過の遅延が生じます。この化合物が受容体をどの程度活性化するか、κ受容体やδ受容体にも作用するかは、ここでは示していません。測定されたデータがある場合は、下の受容体パネルに記載しています。",
    # 分類 GABAergic
    "Voltage-Gated Calcium Channel α2δ Subunit Ligand":
    "電位依存性カルシウムチャネルα2δサブユニットリガンド",
    # 分類 GABAergic
    "Binds to the α2δ-1 subunit of voltage-gated calcium channels (VGCCs), reducing calcium influx at presynaptic nerve terminals. This decreases the release of excitatory neurotransmitters including glutamate, norepinephrine, substance P, and calcitonin gene-related peptide. Despite the name, gabapentinoids do not interact with GABA receptors or GABA metabolism.":
    "電位依存性カルシウムチャネル（VGCC）のα2δ-1サブユニットに結合し、シナプス前神経終末へのカルシウム流入を減少させます。これにより、グルタミン酸、ノルアドレナリン、サブスタンスP、カルシトニン遺伝子関連ペプチドなどの興奮性神経伝達物質の放出が減少します。その名称に反して、ガバペンチノイドはGABA受容体やGABA代謝には作用しません。",
    # 分類 Empathogen
    "Monoamine Releasing Agent (Serotonin-Predominant)":
    "モノアミン放出薬（セロトニン優位）",
    # 分類 Empathogen
    "Increases synaptic serotonin, dopamine, and norepinephrine, with a predominant serotonergic component that distinguishes empathogens from classical stimulants. Many also stimulate the release of oxytocin from the hypothalamus, contributing to prosocial effects, emotional openness, and feelings of empathy and connectedness.":
    "シナプス内のセロトニン、ドパミン、ノルアドレナリンを増加させます。セロトニン作動性の要素が優位である点が、エンパソーゲンと古典的な精神刺激薬との違いです。多くは視床下部からのオキシトシン放出も促し、向社会的な作用、感情的な開放性、共感やつながりの感覚に寄与します。",
    # 分類 Nootropic
    "Cognitive-Enhancing Agent (Nootropic)":
    "認知機能向上薬（ヌートロピック）",
    # 分類 Nootropic
    "Nootropic agents enhance cognitive function through diverse mechanisms which may include modulation of acetylcholine, glutamate, or monoamine neurotransmitter systems; improvement of cerebral blood flow; neuroprotection through antioxidant activity; or modulation of neuroplasticity signaling cascades. Mechanisms vary widely and are substance-specific.":
    "ヌートロピックは、さまざまな機序によって認知機能を高めます。その機序には、アセチルコリン、グルタミン酸、モノアミン神経伝達物質系の調節、脳血流の改善、抗酸化作用による神経保護、神経可塑性シグナルカスケードの調節などが含まれる可能性があります。機序は多岐にわたり、物質ごとに異なります。",
    # 分類 Depressant
    "Central Nervous System Depressant":
    "中枢神経抑制薬",
    # 分類 Depressant
    "Reduces central nervous system excitability, typically through enhancement of inhibitory GABAergic neurotransmission and/or reduction of excitatory glutamatergic neurotransmission. Produces sedation, anxiolysis, and muscle relaxation in a dose-dependent manner.":
    "中枢神経系の興奮性を低下させます。通常は、抑制性のGABA神経伝達の増強と、興奮性のグルタミン酸神経伝達の低下の一方または両方によります。用量依存的に鎮静、抗不安、筋弛緩をもたらします。",
    # 分類 OrexinAntagonist
    "Dual Orexin Receptor Antagonist (DORA)":
    "デュアルオレキシン受容体拮抗薬（DORA）",
    # 分類 OrexinAntagonist
    "Competitively blocks the orexin (hypocretin) receptors OX1R and OX2R, the targets of the wake-promoting neuropeptides orexin-A and orexin-B released from the lateral hypothalamus. Rather than broadly sedating the brain like a GABAergic hypnotic, it withdraws a specific \"stay awake\" drive that stabilizes arousal, permitting the natural transition into sleep with largely preserved sleep architecture and arousability. Because it does not enhance GABA or depress brainstem respiratory centers, it lacks the respiratory-depression synergy and dependence liability of benzodiazepines, Z-drugs, and other GABAergic sedatives.":
    "オレキシン（ヒポクレチン）受容体であるOX1RとOX2Rを競合的に遮断します。これらの受容体は、視床下部外側野から放出される覚醒促進性の神経ペプチド、オレキシンAとオレキシンBの標的です。GABA作動性の催眠薬のように脳全体を鎮静させるのではなく、覚醒を安定させる特定の「起きていよう」とする信号を取り除きます。これにより、睡眠構築と覚醒反応性をおおむね保ったまま、自然に睡眠へ移行できるようにします。GABAを増強せず、脳幹の呼吸中枢も抑制しないため、ベンゾジアゼピン系薬、Z薬、その他のGABA作動性鎮静薬にみられる呼吸抑制の相乗作用や依存性はありません。",
    # 分類 Antidepressant
    "Antidepressant (Monoamine Modulator)":
    "抗うつ薬（モノアミン調節薬）",
    # 分類 Antidepressant
    "Modulates monoamine neurotransmitter systems (serotonin, norepinephrine, and/or dopamine) through various mechanisms including reuptake inhibition, enzyme inhibition, or receptor modulation. The specific mechanism depends on the drug class. Therapeutic effects typically develop over 2–6 weeks.":
    "再取り込み阻害、酵素阻害、受容体の調節など、さまざまな機序によってモノアミン神経伝達物質系（セロトニン、ノルアドレナリン、ドパミンの1つ以上）を調節します。具体的な機序は薬の系統によって異なります。治療効果は通常、2〜6週間かけて現れます。",
    # 分類 Antipsychotic
    "Antipsychotic (Dopamine Receptor Antagonist)":
    "抗精神病薬（ドパミン受容体拮抗薬）",
    # 分類 Antipsychotic
    "Blocks dopamine D2 receptors in the mesolimbic pathway, reducing positive psychotic symptoms. Whether this compound also carries the 5-HT2A antagonism that distinguishes the second-generation agents, and the histamine, muscarinic and adrenergic activity that drives sedation and orthostasis, varies across the class and is not characterized here.":
    "中脳辺縁系経路のドパミンD2受容体を遮断し、精神病の陽性症状を軽減します。第二世代薬を特徴づける5-HT2A受容体拮抗作用や、鎮静と起立性低血圧をもたらすヒスタミン受容体、ムスカリン受容体、アドレナリン受容体への作用をこの化合物が併せ持つかどうかは、同じ系統の中でも異なり、ここでは示していません。",
    # 分類 Analgesic
    "Analgesic Agent":
    "鎮痛薬",
    # 分類 Analgesic
    "Reduces pain perception through mechanisms that may include inhibition of prostaglandin synthesis, activation of endogenous opioid pathways, modulation of descending pain inhibitory circuits, or blockade of peripheral nociceptor sensitization. The specific mechanism depends on the drug class.":
    "痛みの知覚を軽減します。その機序には、プロスタグランジン合成の阻害、内因性オピオイド経路の活性化、下行性疼痛抑制系の調節、末梢侵害受容器の感作の抑制などが含まれる可能性があります。具体的な機序は薬の系統によって異なります。",
    # 分類 Antihistamine
    "Histamine H1 Receptor Antagonist":
    "ヒスタミンH1受容体拮抗薬",
    # 分類 Antihistamine
    "Blocks histamine H1 receptors, reducing the itching, flare, wheal and vasodilation of the histamine response. Whether this compound crosses into the central nervous system (the difference between a sedating first-generation antihistamine with a muscarinic load and a peripherally selective second-generation one) is not characterized here.":
    "ヒスタミンH1受容体を遮断し、ヒスタミン反応によるかゆみ、紅斑、膨疹、血管拡張を軽減します。この化合物が中枢神経系に移行するかどうか（ムスカリン受容体への作用を伴う鎮静性の第一世代抗ヒスタミン薬と、末梢選択的な第二世代抗ヒスタミン薬の違い）は、ここでは示していません。",
    # 分類 Cardiovascular
    "Cardiovascular Agent":
    "心血管系作用薬",
    # 分類 Cardiovascular
    "Modulates cardiovascular function through mechanisms including adrenergic receptor blockade, calcium channel inhibition, renin-angiotensin system modulation, or direct vasodilation. The specific mechanism depends on the drug class.":
    "アドレナリン受容体の遮断、カルシウムチャネルの阻害、レニン・アンジオテンシン系の調節、直接的な血管拡張などの機序によって、心血管機能を調節します。具体的な機序は薬の系統によって異なります。",
    # 分類 Antimicrobial
    "Antimicrobial Agent":
    "抗微生物薬",
    # 分類 Antimicrobial
    "Eliminates or inhibits the growth of microorganisms by targeting microbial-specific processes such as cell wall synthesis, protein synthesis, nucleic acid replication, metabolic pathways, or cell membrane integrity.":
    "細胞壁合成、タンパク質合成、核酸複製、代謝経路、細胞膜の完全性など、微生物に特有の過程を標的とすることで、微生物を死滅させるか、その増殖を抑制します。",
    # 分類 Gastrointestinal
    "Gastrointestinal Agent":
    "消化器系作用薬",
    # 分類 Gastrointestinal
    "Modulates digestive function through mechanisms such as acid secretion inhibition, motility modulation, mucosal protection, or neurotransmitter receptor interactions in the enteric nervous system.":
    "酸分泌の抑制、消化管運動の調節、粘膜保護、腸管神経系における神経伝達物質受容体との相互作用などの機序によって、消化機能を調節します。",
    # 分類 Respiratory
    "Respiratory Agent":
    "呼吸器系作用薬",
    # 分類 Respiratory
    "Modulates airway function through mechanisms including bronchodilation via β2-adrenergic agonism or anticholinergic blockade, anti-inflammatory effects from corticosteroids, mast cell stabilization, or leukotriene receptor antagonism.":
    "β2アドレナリン受容体作動作用や抗コリン作用による気管支拡張、コルチコステロイドによる抗炎症作用、肥満細胞の安定化、ロイコトリエン受容体拮抗などの機序によって、気道機能を調節します。",
    # 分類 Endocrine
    "Endocrine Agent":
    "内分泌系作用薬",
    # 分類 Endocrine
    "Modulates hormonal signaling through receptor agonism or antagonism, enzyme inhibition affecting hormone synthesis or metabolism, or direct hormone replacement. Interacts with the hypothalamic-pituitary-endocrine axes.":
    "受容体への作動作用や拮抗作用、ホルモンの合成や代謝に関わる酵素の阻害、または直接的なホルモン補充によって、ホルモンシグナルを調節します。視床下部・下垂体・内分泌系の各軸に作用します。",
    # 分類 Immunological
    "Immunomodulatory Agent":
    "免疫調節薬",
    # 分類 Immunological
    "Modulates immune system function through mechanisms such as inhibition of inflammatory cytokine production, suppression of T-cell or B-cell activation, complement system modulation, or targeted inhibition of specific immune pathways.":
    "炎症性サイトカイン産生の阻害、T細胞やB細胞の活性化の抑制、補体系の調節、特定の免疫経路の標的阻害などの機序によって、免疫系の機能を調節します。",
    # 分類 Supplement
    "Dietary Supplement":
    "栄養補助食品",
    # 分類 Supplement
    "Supports physiological functions through various mechanisms including enzyme cofactor activity, antioxidant effects, neurotransmitter precursor supply, hormonal modulation, or direct receptor interactions. Mechanisms vary widely and are substance-specific.":
    "酵素の補因子としての活性、抗酸化作用、神経伝達物質の前駆体の供給、ホルモンの調節、受容体への直接的な作用など、さまざまな機序によって生理機能を支えます。機序は多岐にわたり、物質ごとに異なります。",
    # 分類 Other
    "Pharmacological Agent":
    "薬理作用物質",
    # 分類 Other
    "This substance's mechanism may involve several targets or may not be fully known. For detail, see a pharmacology reference.":
    "この物質の作用機序には複数の標的が関与している可能性があるほか、完全にはわかっていない可能性もあります。詳しくは薬理学の参考資料を参照してください。",
}
