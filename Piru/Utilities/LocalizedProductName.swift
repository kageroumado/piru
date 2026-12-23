/// Japanese commercial names for substances already identified by the catalog.
/// Use these labels at display and search boundaries. An explicitly named oral
/// product can be recorded by label even when the catalog lacks a product row.
nonisolated enum LocalizedProductName {
    struct JapaneseName: Sendable {
        let substanceKey: String
        let label: String
        /// Official name of a plain oral product when only its ingredient is in
        /// the catalog. This supplies a record label and no product-specific data.
        var oralProductName: String?
    }

    // Exact equivalents used to display existing logged products. Japanese-only
    // spellings from the MHLW drug-price list also enter via catalog aliases.
    // https://www.kegg.jp/brite/jp08301 (classes 112, 113 and 117)
    static let japanese: [String: JapaneseName] = [
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179045B1021_1
        "abilify": JapaneseName(substanceKey: "aripiprazole", label: "エビリファイ"),
        "anafranil": JapaneseName(substanceKey: "clomipramine", label: "アナフラニール"),
        "atarax": JapaneseName(substanceKey: "hydroxyzine", label: "アタラックス"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124028F1048_2
        "balance": JapaneseName(substanceKey: "chlordiazepoxide", label: "バランス", oralProductName: "Balance"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190023F1024_1
        "belsomra": JapaneseName(substanceKey: "suvorexant", label: "ベルソムラ"),
        // https://www.pmda.go.jp/files/000217869.pdf#page=28
        "benzalin": JapaneseName(substanceKey: "nitrazepam", label: "ベンザリン", oralProductName: "Benzalin"),
        // https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/400061_1124017B1129_2_10
        "cercine tablets": JapaneseName(substanceKey: "diazepam", label: "セルシン錠", oralProductName: "Cercine Tablets"),
        "clozaril": JapaneseName(substanceKey: "clozapine", label: "クロザリル"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179009G1022_1
        "concerta": JapaneseName(substanceKey: "methylphenidate", label: "コンサータ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124023F1029_2
        "constan": JapaneseName(substanceKey: "alprazolam", label: "コンスタン", oralProductName: "Constan"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1171001F1073_2
        "contomin": JapaneseName(substanceKey: "chlorpromazine", label: "コントミン", oralProductName: "Contomin"),
        // https://www.pmda.go.jp/files/000268322.pdf#page=2
        "contol": JapaneseName(substanceKey: "chlordiazepoxide", label: "コントール", oralProductName: "Contol"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179052M1022_2
        "cymbalta": JapaneseName(substanceKey: "duloxetine", label: "サインバルタ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190027F1022_1
        "dayvigo": JapaneseName(substanceKey: "lemborexant", label: "デエビゴ"),
        "depakene": JapaneseName(substanceKey: "valproate", label: "デパケン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179025C1054_2
        "depas": JapaneseName(substanceKey: "etizolam", label: "デパス"),
        "desyrel": JapaneseName(substanceKey: "trazodone", label: "デジレル", oralProductName: "Desyrel"),
        // https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/530169_2329009C2055_4_06
        "dogmatyl": JapaneseName(substanceKey: "sulpiride", label: "ドグマチール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124030F1029_2
        "doral": JapaneseName(substanceKey: "quazepam", label: "ドラール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124001B1039_2
        "eurodin": JapaneseName(substanceKey: "estazolam", label: "ユーロジン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124026F1022_1
        "grandaxin": JapaneseName(substanceKey: "tofisopam", label: "グランダキシン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124007F1020_4
        "halcion": JapaneseName(substanceKey: "triazolam", label: "ハルシオン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124017B1145_2
        "horizon tablets": JapaneseName(substanceKey: "diazepam", label: "ホリゾン錠", oralProductName: "Horizon Tablets"),
        "imovane": JapaneseName(substanceKey: "zopiclone", label: "アモバン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179057G1021_2
        "intuniv": JapaneseName(substanceKey: "guanfacine", label: "インチュニブ"),
        "invega": JapaneseName(substanceKey: "paliperidone", label: "インヴェガ"),
        "lamictal": JapaneseName(substanceKey: "lamotrigine", label: "ラミクタール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1139003C1052_2
        "landsen": JapaneseName(substanceKey: "clonazepam", label: "ランドセン", oralProductName: "Landsen"),
        "latuda": JapaneseName(substanceKey: "lurasidone", label: "ラツーダ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124009F1223_1
        "lendormin": JapaneseName(substanceKey: "brotizolam", label: "レンドルミン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179054F1022_1
        // Piru stores escitalopram under Citalopram with the S isomer facet.
        "lexapro": JapaneseName(substanceKey: "citalopram", label: "レクサプロ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124020C1045_2
        "lexotan": JapaneseName(substanceKey: "bromazepam", label: "レキソタン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179048B1025_1
        "lonasen": JapaneseName(substanceKey: "blonanserin", label: "ロナセン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124010F1030_3
        "loramet": JapaneseName(substanceKey: "lormetazepam", label: "ロラメット", oralProductName: "Loramet"),
        // https://www.kegg.jp/medicus-bin/japic_med?japic_code=00055513
        "lullan": JapaneseName(substanceKey: "perospirone", label: "ルーラン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1129010F1028_1
        // Piru stores eszopiclone under Zopiclone with the S isomer facet.
        "lunesta": JapaneseName(substanceKey: "zopiclone", label: "ルネスタ"),
        "luvox": JapaneseName(substanceKey: "fluvoxamine", label: "ルボックス"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190017F1029_3
        "lyrica": JapaneseName(substanceKey: "pregabalin", label: "リリカ"),
        // https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/780009_1124029F1026_1_17
        // The catalog uses Ronlax for ethyl loflazepate (CAS 29177-84-2).
        "meilax": JapaneseName(substanceKey: "ronlax", label: "メイラックス"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124025C1030_2
        "melex": JapaneseName(substanceKey: "mexazolam", label: "メレックス"),
        "myslee": JapaneseName(substanceKey: "zolpidem", label: "マイスリー"),
        // https://www.pmda.go.jp/PmdaSearch/rdSearch/02/1139006C1030
        "mystan": JapaneseName(substanceKey: "clobazam", label: "マイスタン"),
        // https://www.pmda.go.jp/files/000217869.pdf#page=28
        "nelbon": JapaneseName(substanceKey: "nitrazepam", label: "ネルボン", oralProductName: "Nelbon"),
        "paxil": JapaneseName(substanceKey: "paroxetine", label: "パキシル"),
        "paxil cr": JapaneseName(substanceKey: "paroxetine", label: "パキシルCR"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190033F1028_1
        "quviviq": JapaneseName(substanceKey: "daridorexant", label: "クービビック"),
        "remeron": JapaneseName(substanceKey: "mirtazapine", label: "レメロン"),
        // https://www.pmda.go.jp/files/000217824.pdf#page=26
        "restas": JapaneseName(substanceKey: "flutoprazepam", label: "レスタス"),
        "rexulti": JapaneseName(substanceKey: "brexpiprazole", label: "レキサルティ"),
        // https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/672173_1129006F1021_3_04
        "rhythmy": JapaneseName(substanceKey: "rilmazafone", label: "リスミー"),
        "risperdal": JapaneseName(substanceKey: "risperidone", label: "リスパダール"),
        "risperdal consta": JapaneseName(substanceKey: "risperidone", label: "リスパダール コンスタ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179009F1035_1
        "ritalin": JapaneseName(substanceKey: "methylphenidate", label: "リタリン"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1139003C1044_2
        "rivotril": JapaneseName(substanceKey: "clonazepam", label: "リボトリール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179012D1036_2
        "rize": JapaneseName(substanceKey: "clotiazepam", label: "リーゼ"),
        // https://www.pmda.go.jp/safety/info-services/drugs/calling-attention/safety-info/0099.html
        "rohypnol": JapaneseName(substanceKey: "flunitrazepam", label: "ロヒプノール錠"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190016F1024_1
        "rozerem": JapaneseName(substanceKey: "ramelteon", label: "ロゼレム"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1129008F1039_2
        "sediel": JapaneseName(substanceKey: "tandospirone", label: "セディール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124014B1036_3
        "sepazon": JapaneseName(substanceKey: "cloxazolam", label: "セパゾン", oralProductName: "Sepazon"),
        "serenace": JapaneseName(substanceKey: "haloperidol", label: "セレネース内服"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124013B1031_3
        "serenal": JapaneseName(substanceKey: "oxazolam", label: "セレナール", oralProductName: "Serenal"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179042C1023_3
        "seroquel": JapaneseName(substanceKey: "quetiapine", label: "セロクエル"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124008F1024_1
        "silece tablets": JapaneseName(substanceKey: "flunitrazepam", label: "サイレース錠", oralProductName: "Silece Tablets"),
        // https://www.pmda.go.jp/PmdaSearch/bookSearch/01/14987901007303#page=1
        "solanax": JapaneseName(substanceKey: "alprazolam", label: "ソラナックス", oralProductName: "Solanax"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179050M1023_1
        "strattera": JapaneseName(substanceKey: "atomoxetine", label: "ストラテラ"),
        "sycrest": JapaneseName(substanceKey: "asenapine", label: "シクレスト"),
        "tegretol": JapaneseName(substanceKey: "carbamazepine", label: "テグレトール"),
        "tofranil": JapaneseName(substanceKey: "imipramine", label: "トフラニール"),
        "toledomin": JapaneseName(substanceKey: "milnacipran", label: "トレドミン"),
        "trintellix": JapaneseName(substanceKey: "vortioxetine", label: "トリンテリックス"),
        // https://www.pmda.go.jp/PmdaSearch/iyakuDetail/ResultDataSetPDF/530169_1179002F1068_3_10
        "tryptanol": JapaneseName(substanceKey: "amitriptyline", label: "トリプタノール"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1190034F1022_2
        "vorzzz": JapaneseName(substanceKey: "vornorexant", label: "ボルズィ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1179059M1024_2
        "vyvanse": JapaneseName(substanceKey: "lisdexamfetamine", label: "ビバンセ"),
        // https://www.pmda.go.jp/PmdaSearch/rdDetail/iyaku/1124022F1067_3
        "wypax": JapaneseName(substanceKey: "lorazepam", label: "ワイパックス", oralProductName: "Wypax"),
        "zoloft": JapaneseName(substanceKey: "sertraline", label: "ジェイゾロフト"),
        "zyprexa": JapaneseName(substanceKey: "olanzapine", label: "ジプレキサ"),
        "zyprexa zydis": JapaneseName(substanceKey: "olanzapine", label: "ジプレキサ ザイディス"),
    ]

    static func displayName(_ product: String, for substance: String) -> String {
        displayName(product, for: substance, inJapanese: ContentLanguage.current == .ja && !LocalizedSubstanceName.usesEnglishNames)
    }

    static func displayName(_ product: String, for substance: String, inJapanese: Bool) -> String {
        guard inJapanese, let name = japanese[product.lowercased()],
              name.substanceKey == substance.lowercased()
        else { return product }
        return name.label
    }
}
