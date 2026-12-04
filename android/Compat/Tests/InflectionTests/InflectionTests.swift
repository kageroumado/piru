import Testing

/// Every counted phrase in the catalog, as its English key and Spanish translation format it,
/// read through `AndroidInflection` the way the Android build resolves it.
@Suite("AndroidInflection")
struct AndroidInflectionTests {
    @Test(arguments: [
        ("^[2 dose](inflect: true)", "2 doses"),
        ("^[2 staged dose](inflect: true)", "2 staged doses"),
        ("A meal delays ^[3 dose](inflect: true) by up to ~1h", "A meal delays 3 doses by up to ~1h"),
        ("^[2 entry](inflect: true)", "2 entries"),
        ("^[2 entry](inflect: true) syncing", "2 entries syncing"),
        ("^[4 group](inflect: true)", "4 groups"),
        ("^[2 interaction](inflect: true) detected", "2 interactions detected"),
        ("^[2 item](inflect: true), all logged today", "2 items, all logged today"),
        ("Log ^[3 Item](inflect: true)", "Log 3 Items"),
        ("^[5 more combination](inflect: true)", "5 more combinations"),
        ("^[2 other substance](inflect: true)", "2 other substances"),
        ("^[12 substance](inflect: true)", "12 substances"),
        ("^[0 tag](inflect: true)", "0 tags"),
    ])
    func `English phrases take the plural for every count but one`(_ text: String, _ expected: String) {
        #expect(AndroidInflection.resolve(text, language: "en-US") == expected)
    }

    @Test(arguments: [
        ("^[2 dosis](inflect: true)", "2 dosis"),
        ("^[2 dosis preparada](inflect: true)", "2 dosis preparadas"),
        ("Una comida retrasa ^[3 dosis](inflect: true) hasta ~1 h", "Una comida retrasa 3 dosis hasta ~1 h"),
        ("^[2 registro](inflect: true)", "2 registros"),
        ("Sincronizando ^[2 registro](inflect: true)", "Sincronizando 2 registros"),
        ("^[4 grupo](inflect: true)", "4 grupos"),
        ("^[2 interacción detectada](inflect: true)", "2 interacciones detectadas"),
        ("^[2 elemento](inflect: true), todo registrado hoy", "2 elementos, todo registrado hoy"),
        ("Registrar ^[3 elemento](inflect: true)", "Registrar 3 elementos"),
        ("^[5 combinación más](inflect: true)", "5 combinaciones más"),
        ("^[2 sustancia más](inflect: true)", "2 sustancias más"),
        ("^[12 sustancia](inflect: true)", "12 sustancias"),
        ("^[0 etiqueta](inflect: true)", "0 etiquetas"),
    ])
    func `Spanish phrases agree in number, adjectives included`(_ text: String, _ expected: String) {
        #expect(AndroidInflection.resolve(text, language: "es-419") == expected)
    }

    @Test(arguments: [
        ("^[2 combinação](inflect: true)", "2 combinações"),
        ("^[5 combinação a mais](inflect: true)", "5 combinações a mais"),
        ("^[3 cor](inflect: true)", "3 cores"),
        ("^[3 dose na fila](inflect: true)", "3 doses na fila"),
        ("^[2 interação detectada](inflect: true)", "2 interações detectadas"),
        ("^[4 item](inflect: true)", "4 itens"),
        ("^[2 outra substância](inflect: true)", "2 outras substâncias"),
        ("^[2 unidade personalizada](inflect: true)", "2 unidades personalizadas"),
        ("^[2 experiência](inflect: true)", "2 experiências"),
        ("^[0 etiqueta](inflect: true)", "0 etiqueta"),
        ("^[1 registro](inflect: true)", "1 registro"),
    ])
    func `Portuguese phrases agree in number, and zero takes the singular`(_ text: String, _ expected: String) {
        #expect(AndroidInflection.resolve(text, language: "pt-BR") == expected)
    }

    @Test(arguments: [
        ("^[2 association supplémentaire](inflect: true)", "2 associations supplémentaires"),
        ("^[3 couleur](inflect: true)", "3 couleurs"),
        ("^[3 dose en attente](inflect: true)", "3 doses en attente"),
        ("^[2 interaction détectée](inflect: true)", "2 interactions détectées"),
        ("^[4 favori](inflect: true)", "4 favoris"),
        ("^[2 autre substance](inflect: true)", "2 autres substances"),
        ("^[2 élément](inflect: true)", "2 éléments"),
        ("^[0 résultat](inflect: true)", "0 résultat"),
    ])
    func `French phrases agree in number, and zero takes the singular`(_ text: String, _ expected: String) {
        #expect(AndroidInflection.resolve(text, language: "fr") == expected)
    }

    @Test(arguments: [
        ("Записать ^[3 элемента](inflect: true)", "Записать 3 элемента"),
        ("^[5 доз](inflect: true)", "5 доз"),
        ("^[21 запись](inflect: true)", "21 запись"),
        ("обнаружено 2 взаимодействия", "обнаружено 2 взаимодействия"),
    ])
    func `Russian runs keep the form the catalog's plural variation chose`(_ text: String, _ expected: String) {
        #expect(AndroidInflection.resolve(text, language: "ru-RU") == expected)
    }

    @Test(arguments: [
        ("combinação", "combinações"), ("cor", "cores"), ("item", "itens"), ("anual", "anuais"),
        ("papel", "papéis"), ("lápis", "lápis"), ("fácil", "fáceis"), ("dose", "doses"),
    ])
    func `Portuguese plural rules`(_ word: String, _ plural: String) {
        #expect(AndroidInflection.portuguesePlural(word) == plural)
    }

    @Test(arguments: [
        ("principal", "principaux"), ("niveau", "niveaux"), ("prix", "prix"), ("festival", "festivals"),
    ])
    func `French plural rules`(_ word: String, _ plural: String) {
        #expect(AndroidInflection.frenchPlural(word) == plural)
    }

    @Test
    func `A count of one leaves the phrase as written`() {
        #expect(AndroidInflection.resolve("^[1 dose](inflect: true)", language: "en") == "1 dose")
        #expect(AndroidInflection.resolve("^[1 interacción detectada](inflect: true)", language: "es") == "1 interacción detectada")
    }

    @Test
    func `Chinese text and runs without inflection lose only the markup`() {
        #expect(AndroidInflection.resolve("2 份剂量", language: "zh-Hans") == "2 份剂量")
        #expect(AndroidInflection.resolve("^[2 dose](morphology: {number: \"one\"})", language: "en") == "2 dose")
        #expect(AndroidInflection.resolve("no count ^[here](inflect: true)", language: "en") == "no count here")
        #expect(AndroidInflection.resolve("unclosed ^[2 dose", language: "en") == "unclosed ^[2 dose")
    }

    @Test
    func `The phrase ends at its first preposition`() {
        #expect(AndroidInflection.resolve("^[2 dose of caffeine](inflect: true)", language: "en") == "2 doses of caffeine")
        #expect(AndroidInflection.resolve("^[2 dosis de carga](inflect: true)", language: "es") == "2 dosis de carga")
    }

    @Test(arguments: [
        ("box", "boxes"), ("batch", "batches"), ("day", "days"), ("study", "studies"),
        ("child", "children"), ("series", "series"),
    ])
    func `English plural rules`(_ word: String, _ plural: String) {
        #expect(AndroidInflection.englishPlural(word) == plural)
    }

    @Test(arguments: [
        ("examen", "exámenes"), ("volumen", "volúmenes"), ("vez", "veces"), ("mes", "meses"),
        ("autobús", "autobuses"), ("país", "países"), ("análisis", "análisis"), ("ley", "leyes"),
        ("café", "cafés"), ("papel", "papeles"), ("camión", "camiones"),
    ])
    func `Spanish plural rules`(_ word: String, _ plural: String) {
        #expect(AndroidInflection.spanishPlural(word) == plural)
    }
}
