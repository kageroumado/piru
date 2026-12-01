import Foundation

/// Korean titles for the substances KJournal's Korean substance list names.
///
/// The bundled `piru-substances.sqlite` is upstream's, downloaded and
/// checksum-verified at build time, so a missing `ko` row cannot be added to its
/// `localized_names` table here. This table carries those titles in the app
/// instead, and ``SubstanceStore`` merges them into the localized-name table and
/// the search index at launch — so a Korean reader sees 디펜히드라민, typing it
/// finds Diphenhydramine, and Settings ▸ Substance Names ▸ English names still
/// turns them back into the canonical spelling.
///
/// Source: KJournal's Korean substance list (`KJournal/KJournal-iOS`
/// `port/i18n/substance_names.ko.json`, itself the Korean `assets/Substances.json`
/// the KJournal app ships). Only names whose Korean spelling differs from the
/// canonical Latin name are listed; everything else keeps its canonical name, as
/// research chemicals and code names (2C-B, MDMA) do in every language.
nonisolated enum KoreanSubstanceNames {
    /// The `localized_names.lang` tag these titles answer to.
    static let languageTag = "ko"

    /// Canonical name (as written in `substances.canonical_name`) -> Korean title.
    static let table: [String: String] = [
        "1,4-Butanediol": "1,4-부탄디올",
        "2-Aminoindane": "2-아미노인단",
        "5-Hydroxytryptophan": "5-하이드록시트립토판",
        "Acetylfentanyl": "아세틸펜타닐",
        "Adrafinil": "아드라피닐",
        "Alcohol": "알코올",
        "Allylescaline": "알릴에스칼린",
        "Alpha-GPC": "알파-GPC",
        "Alprazolam": "알프라졸람",
        "Amphetamine": "암페타민",
        "Aniracetam": "아니라세탐",
        "Apomorphine": "아포모르핀",
        "Ayahuasca": "아야와스카",
        "Baclofen": "바클로펜",
        "Benzydamine": "벤지다민",
        "Blue Lotus": "블루 로터스",
        "Bromantane": "브로만탄",
        "Bromazepam": "브로마제팜",
        "Bromazolam": "브로마졸람",
        "Bufotenin": "부포테닌",
        "Buprenorphine": "부프레노르핀",
        "Buspirone": "부스피론",
        "Caffeine": "카페인",
        "Cannabis": "대마",
        "Carisoprodol": "카리소프로돌",
        "Chlordiazepoxide": "클로르디아제폭사이드",
        "Choline bitartrate": "콜린 비타르트레이트",
        "Cinolazepam": "시놀라제팜",
        "Clonazepam": "클로나제팜",
        "Clonazolam": "클로나졸람",
        "Clonidine": "클로니딘",
        "Cocaine": "코카인",
        "Codeine": "코데인",
        "Coluracetam": "콜루라세탐",
        "Cyclazodone": "사이클라조돈",
        "Datura": "다투라",
        "Desomorphine": "데소모르핀",
        "Dextromethorphan": "덱스트로메토르판",
        "Dextropropoxyphene": "덱스트로프로폭시펜",
        "Diazepam": "디아제팜",
        "Diclazepam": "디클라제팜",
        "Dihydrocodeine": "디히드로코데인",
        "Diphenhydramine": "디펜히드라민",
        "Diphenidine": "디페니딘",
        "Efavirenz": "에파비렌즈",
        "Ephedrine": "에페드린",
        "Escaline": "에스칼린",
        "Ethylmorphine": "에틸모르핀",
        "Ethylone": "에틸론",
        "Ethylphenidate": "에틸페니데이트",
        "Etizolam": "에티졸람",
        "Etomidate": "에토미데이트",
        "Fenethylline": "페네틸린",
        "Fentanyl": "펜타닐",
        "Flualprazolam": "플루알프라졸람",
        "Flubromazepam": "플루브로마제팜",
        "Flubromazolam": "플루브로마졸람",
        "Flunitrazepam": "플루니트라제팜",
        "Flunitrazolam": "플루니트라졸람",
        "Gabapentin": "가바펜틴",
        "Galantamine": "갈란타민",
        "Haloperidol": "할로페리돌",
        "Heroin": "헤로인",
        "Hydrocodone": "하이드로코돈",
        "Hydromorphone": "하이드로모르폰",
        "Ibogaine": "이보가인",
        "Isopropylphenidate": "이소프로필페니데이트",
        "Ketamine": "케타민",
        "Kratom": "크라톰",
        "Lisdexamfetamine": "리스덱삼페타민",
        "Lorazepam": "로라제팜",
        "Melatonin": "멜라토닌",
        "Memantine": "메만틴",
        "Mephedrone": "메페드론",
        "Mephenaqualone": "메페나퀄론",
        "Mescaline": "메스칼린",
        "Methadone": "메타돈",
        "Methamphetamine": "메스암페타민",
        "Methaqualone": "메타퀄론",
        "Methcathinone": "메트카티논",
        "Methiopropamine": "메티오프로파민",
        "Methoxetamine": "메톡세타민",
        "Methoxphenidine": "메톡스페니딘",
        "Methylone": "메틸론",
        "Methylphenidate": "메틸페니데이트",
        "Metizolam": "메티졸람",
        "Midazolam": "미다졸람",
        "Mirtazapine": "미르타자핀",
        "Modafinil": "모다피닐",
        "Morphine": "모르핀",
        "Myristicin": "미리스티신",
        "N-Acetylcysteine": "N-아세틸시스테인",
        "Naloxone": "날록손",
        "Nicotine": "니코틴",
        "Nifoxipam": "니폭시팜",
        "Nitrous": "아산화질소",
        "O-desmethyltramadol": "O-데스메틸트라마돌",
        "Oxazepam": "옥사제팜",
        "Oxiracetam": "옥시라세탐",
        "Oxycodone": "옥시코돈",
        "Oxymorphone": "옥시모르폰",
        "Pentedrone": "펜테드론",
        "Pentobarbital": "펜토바르비탈",
        "Pethidine": "페티딘",
        "Phenazepam": "페나제팜",
        "Phenibut": "페니부트",
        "Phenobarbital": "페노바르비탈",
        "Phenylpiracetam": "페닐피라세탐",
        "Piracetam": "피라세탐",
        "Poppers": "팝퍼스",
        "Pramiracetam": "프라미라세탐",
        "Pregabalin": "프레가발린",
        "Prochlorperazine": "프로클로르페라진",
        "Progesterone": "프로게스테론",
        "Prolintane": "프로린테인",
        "Promethazine": "프로메타진",
        "Propylhexedrine": "프로필헥세드린",
        "Proscaline": "프로스칼린",
        "Psilocin": "실로신",
        "Psilocybin": "실로시빈",
        "Psilocybin mushrooms": "실로시빈 버섯",
        "Pyrazolam": "피라졸람",
        "Quetiapine": "퀘티아핀",
        "Risperidone": "리스페리돈",
        "Rolicyclidine": "로리사이클리딘",
        "Salvinorin A": "살비노린 A",
        "Secobarbital": "세코바르비탈",
        "Sufentanil": "수펜타닐",
        "Tapentadol": "타펜타돌",
        "Temazepam": "테마제팜",
        "Theacrine": "테아크린",
        "Tianeptine": "티아네프틴",
        "Tramadol": "트라마돌",
        "Triazolam": "트리아졸람",
        "Zolpidem": "졸피뎀",
        "Zopiclone": "조피클론",
    ]

    /// The table keyed the way the display path looks a substance up.
    static let byCanonicalName: [String: String] = Dictionary(
        table.map { ($0.key.lowercased(), $0.value) },
        uniquingKeysWith: { first, _ in first },
    )

    /// The titles as search-index rows: the key a typed query normalizes to, the
    /// title to display when it matched, and the substance it names. A Korean
    /// query is only lowercased (Hangul has no case), so the key is the title
    /// lowercased — not the pipeline's NFKD fold, which decomposes syllables into
    /// jamo and would no longer match what a keyboard produces.
    static func aliasRows(
        substanceID: (String) -> Int64?,
    ) -> [(normalized: String, display: String, id: Int64)] {
        var rows: [(normalized: String, display: String, id: Int64)] = []
        rows.reserveCapacity(table.count)
        for (canonicalName, korean) in table {
            guard let id = substanceID(canonicalName.lowercased()) else { continue }
            rows.append((normalized: korean.lowercased(), display: korean, id: id))
        }
        return rows
    }

    /// `names` with these titles merged in as `localized_names` rows, for
    /// installing into ``LocalizedSubstanceName`` beside the database's own.
    static func merging(into names: [String: [String: String]]) -> [String: [String: String]] {
        var merged = names
        for (canonicalName, korean) in byCanonicalName {
            merged[canonicalName, default: [:]][languageTag] = korean
        }
        return merged
    }
}
