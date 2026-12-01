# French (fr) — register and glossary

The French table is `localization/fr_translations.py` (English catalog key → French), applied by
`translate_catalog.py`. Every new line follows these rules.

## Register

- **Tutoiement.** A sentence that addresses the reader uses *tu* ("Ton journal est intact", "Note quelques
  doses"), as Spanish uses *tú* and Chinese 你.
- **Buttons, menu items, titles and row labels are infinitives or noun phrases** ("Ajouter une note",
  "Noter une dose", "Heure de fin"), the form Apple's French uses.
- **Sentence case** ("Saisie rapide", never "Saisie Rapide"). Proper nouns keep their capitals.
- **The English voice carries over:** plain, anti-guilt, assumes competence. Piru is a reference, a record
  and a model. A translation never adds advice, a warning or a judgment the English lacks, and never drops
  a sentence the English has.
- **"Réduction des risques" never appears**, as "harm reduction" never appears in English.
- **A label stays about as short as its English.** Rows, chips and buttons have the English width to fit in.

## Typography

- Apostrophe is `’` (U+2019).
- A no-break space (U+00A0) goes before `:` `;` `!` `?` `%` and inside `« »`. No space before `,` or `.`.
- Quotation marks are `« »`.
- Ellipsis is `…`, as in the English key.
- Decimal comma in numbers written into the text ("0,02 g"). Placeholders are left alone: the app formats
  those for the locale.
- Times are 24-hour. Hours and minutes abbreviate to `h` and `min`.

## Format rules

- A translation carries exactly the placeholders of its key (`%@`, `%lld`, `%.1f`, `%%`, …).
- When the French order differs from the English, **every** placeholder in that string takes its position:
  `%1$@`, `%2$lld`, … numbered by the English order.
- `**bold**` markers, line breaks and `^[… ](inflect: true)` markup are kept; the noun inside the inflection
  markup is the French singular (`^[%lld dose](inflect: true)`).
- Piru, skin names (Tsuki, Yuki, Gatsby, …), brand names, Face ID, Touch ID, iCloud, Dynamic Island and
  strings already in another language (emergency-number labels) are left as they are.
- Substance and class names use the French pharmacological form (kétamine, caféine, paracétamol,
  benzodiazépine).

## Glossary

| English | French |
|---|---|
| dose | dose |
| log (verb) | noter |
| save | enregistrer |
| entry | entrée |
| Quick Log | Saisie rapide |
| Journal · Library · Tools · Insights · Search | Journal · Bibliothèque · Outils · Analyses · Recherche |
| Settings | Réglages |
| substance | substance |
| session | session |
| timeline | chronologie |
| half-life | demi-vie |
| onset | début des effets (label: début) |
| come-up · peak · offset | montée · pic · descente |
| comedown | descente |
| afterglow | afterglow |
| after-effects | effets résiduels |
| baseline | ligne de base |
| threshold | seuil |
| dose tiers: threshold, light, common, strong, heavy | seuil, légère, courante, forte, très forte |
| redose | redose (noun), reprendre une dose (verb) |
| route (of administration) | voie (d’administration) |
| insufflated | par voie nasale |
| tolerance | tolérance |
| steady state | état d’équilibre |
| clearance · bioavailability | clairance · biodisponibilité |
| receptor · affinity · agonist · antagonist | récepteur · affinité · agoniste · antagoniste |
| reuptake inhibitor · releasing agent | inhibiteur de la recapture · agent libérateur |
| stimulant · depressant · psychedelic · dissociative · deliriant · empathogen · opioid | stimulant · dépresseur · psychédélique · dissociatif · délirogène · empathogène · opioïde |
| SSRI · SNRI · MAOI · CNS | ISRS · IRSNa · IMAO · SNC |
| interaction | interaction |
| meds · My Meds | médicaments · Mes médicaments |
| supplement | complément |
| tablet · capsule | comprimé · gélule |
| inventory · in stock | stock · en stock |
| regimen | schéma |
| reminder | rappel |
| check-in | point d’étape |
| skin | thème |
| favorite | favori |
| backup | sauvegarde |
| passcode | code |
| Live Activity | Activité en direct |
| Lock Screen · Home Screen | écran verrouillé · écran d’accueil |
| Apple Health | Santé |
| overdose | surdose |
| emergency services | les secours |
| grapefruit | pamplemousse |
| Not medical advice | Ceci n’est pas un avis médical |
