# Turkish (tr) — register and glossary

The Turkish table is `localization/tr_translations.py` (English catalog key → Turkish), applied by
`translate_catalog.py`. Every new line follows these rules.

## Register

- **Sen, not siz.** A sentence that addresses the reader uses informal *sen* ("Günlüğün olduğu gibi
  duruyor", "Birkaç doz kaydet"), as Spanish uses *tú* and French *tu*.
- **Buttons, menu items, titles and row labels are bare imperatives or noun phrases** ("Not ekle",
  "Doz kaydet", "Bitiş saati").
- **Warnings, emergency and legal copy use *sen* too** ("Tıbbi yardım al"), never an impersonal passive
  ("Tıbbi yardım alınmalıdır").
- **Sentence case** ("Hızlı kayıt", never "Hızlı Kayıt"). Proper nouns and Apple's feature names keep
  their capitals (Kilitli Ekran, Ana Ekran, Canlı Etkinlik).
- **The English voice carries over:** plain, anti-guilt, assumes competence. Piru is a reference, a
  record and a model. A translation never adds advice, a warning or a judgment the English lacks, never
  drops a sentence the English has, and never softens a substance, dose or use term.
- **"Zarar azaltma" never appears**, as "harm reduction" never appears in English.
- **Hedges stay hedges.** "commonly reported" is "sıkça bildirilir", never a bare statement of frequency;
  "may", "likely" and "estimated" keep their uncertainty.
- **Slang where the English is slang** (come-up, comedown, crash, trip, wired). Warnings, emergency copy
  and pharmacology stay plain.
- **Write Turkish, not English in Turkish words.** Rebuild the sentence in Turkish order.
- **A label stays about as short as its English.** Rows, chips and buttons have the English width to fit.

## Typography

- Quotation marks are `“ ”`. Ellipsis is `…`. An apostrophe is `’`.
- The percent sign goes **before** the number: `%25`. In a format key this is `%%%lld` or `%%%@`.
- Decimal comma and thousands point in numbers written into text ("0,02 g", "1.000"). Placeholders are
  left alone: the app formats those for the locale.
- Times are 24-hour. Hours, minutes and seconds abbreviate to `sa`, `dk` and `sn`; a day count reads `gün` (never
  `g`, which is grams).
- Dotted and dotless i are distinct letters: `İ`/`i`, `I`/`ı`.

## Format rules

- A translation carries exactly the placeholders of its key (`%@`, `%lld`, `%.1f`, `%%`, …). The one
  exception is the plural-suffix `%@` below.
- When the Turkish order differs from the English, **every** placeholder in that string takes its
  position: `%1$@`, `%2$lld`, … numbered by the English order.
- `**bold**` markers, line breaks and links are kept.
- **No suffix on a placeholder (text, number or time) or a name the app fills in.** Vowel harmony and
  consonant assimilation cannot be known, so never `%@’ye`, `%@(y)i`, `%lld’de` or `%@’ten`; recast around a noun ("%@ maddesine") or a colon ("Silinsin mi: %@").
- **A noun after a number is singular** ("3 doz", "5 kayıt"). `^[… ](inflect: true)` markup is removed
  and the phrase written plainly: `"^[%lld dose](inflect: true)"` → `"%lld doz"`.
- A `%@` the English uses as a plural suffix ("%lld interaction%@") is dropped; since every placeholder
  must then be positional, write the others as `%1$lld` and omit that position.
- Piru, skin names (Tsuki, Yuki, Gatsby, …), brand names, Face ID, Touch ID, iCloud, Dynamic Island,
  chemistry abbreviations (Cmax, LogP, SMILES, CYP2D6, 5-HT2A, NMDA, GABA-A), units and strings already
  in another language (emergency-number labels) are left as they are.
- Substance and class names use the Turkish pharmacological form (ketamin, kafein, parasetamol,
  benzodiazepin). Code names (MDMA, LSD, 2C-B, THC) stay as they are.

## Glossary

| English | Turkish |
|---|---|
| dose | doz |
| active (a dose, substance, session) | aktif (“etkin” is an enabled setting or source) |
| device | cihaz |
| metabolizer · reuptake blocker · tachyphylaxis | metabolizör · geri alım blokeri · taşifilaksi |
| spreadsheet · diagnostic logs | hesap tablosu · tanılama kayıtları |
| aggregated · curated | toplanmış · elle derlenmiş |
| log (verb) · logged | kaydet (“Doz kaydet”) · kaydedilen (adjective), Kaydedildi (state) |
| log, entry (noun) | kayıt |
| save · delete · remove · edit · add | kaydet · sil · kaldır · düzenle · ekle |
| Done · Cancel · Close | Bitti · Vazgeç · Kapat |
| Quick Log | Hızlı kayıt |
| Journal · Library · Tools · Insights · Search | Günlük · Kütüphane · Araçlar · Analizler · Ara |
| Settings | Ayarlar |
| substance | madde |
| session | seans (deliberate; “oturum” reads as a sign-in) |
| experience | deneyim |
| timeline | zaman çizelgesi |
| half-life | yarı ömür |
| onset | etki başlangıcı (label: Başlangıç) |
| come-up · peak · offset | yükseliş · zirve · iniş |
| afterglow | afterglow (a deliberate English borrowing) |
| trip · bad trip · wired | trip · kötü trip · tetikte (stimulant activation; “gergin” is tense or anxious) |
| comedown · crash | düşüş · çöküş |
| after-effects | artçı etkiler |
| baseline | temel düzey |
| total (duration) | toplam |
| dose tiers: threshold, light, common, strong, heavy | eşik, hafif, orta, güçlü, ağır |
| Common (substances, key `library.common`) · most common | Yaygın · en sık |
| staged (the Quick Log tray) | hazırdaki · hazırla |
| About right (dose rating) | Tam kararında |
| redose | ek doz (noun), ek doz almak (verb) |
| route (of administration) | uygulama yolu |
| oral · sublingual · buccal · insufflated · smoked · vaporized · inhaled | ağızdan (chip: Oral) · dil altı · yanak içi · burundan · dumanla · buhar yoluyla · solunum yoluyla |
| rectal · transdermal · subcutaneous · intramuscular · intravenous | rektal · deriden · deri altı · kas içi · damar içi |
| tolerance · cross-tolerance | tolerans · çapraz tolerans |
| push-back (conditioned, compensatory) | karşı tepki |
| releaser | salıverici; after a noun, salıvericisi (“serotonin salıvericileri”) |
| withdrawal | yoksunluk |
| steady state | kararlı durum |
| clearance · bioavailability | klerens · biyoyararlanım |
| receptor · affinity · agonist · antagonist | reseptör · afinite · agonist · antagonist |
| reuptake inhibitor · releasing agent | geri alım inhibitörü · salıverici ajan |
| stimulant · depressant · psychedelic · dissociative · deliriant · empathogen · opioid | uyarıcı · depresan · psikedelik · disosiyatif · deliryan · empatojen · opioid |
| SSRI · SNRI · MAOI · CNS | SSRI · SNRI · MAOI · MSS |
| interaction · combination | etkileşim · kombinasyon |
| med · meds · My Meds | ilaç · ilaçlar · İlaçlarım |
| supplement | takviye |
| tab · cap · drop · unit (after an amount) | tablet · kapsül · damla · ünite |
| inventory · in stock | envanter · stokta |
| regimen | kullanım düzeni (narrow label: düzen) |
| due · taken · skipped | vakti geldi (badge: bekliyor) · alındı · atlandı |
| reminder · check-in | hatırlatıcı · durum kontrolü |
| skin (UI theme) | tema |
| favorite · profile · tab (UI) | favori · profil · sekme |
| tag · note | etiket · not |
| backup · restore | yedek · geri yükle |
| recovery copy · recovery snapshot | kurtarma kopyası |
| passphrase (backups) · passcode (app lock) | parola · erişim kodu |
| decoy (journal, passcode) | sahte |
| model · modeled · estimate | model · modellenen · tahmin |
| In Your Body · body load | Vücudunda · vücut yükü |
| stores (dopamine vesicle stores) | depolar |
| Live Activity · Lock Screen · Home Screen | Canlı Etkinlik · Kilitli Ekran · Ana Ekran |
| Apple Health | Sağlık |
| overdose | aşırı doz |
| emergency services | acil yardım (never “acil servis”, a hospital’s ER) |
| grapefruit | greyfurt |
| Not medical advice | Tıbbi tavsiye değildir |
