# Brazilian Portuguese (pt-BR) — register and glossary

The Brazilian Portuguese table is `localization/pt_br_translations.py` (English catalog key → Portuguese),
applied by `translate_catalog.py`. Every new line follows these rules.

## Register

- **Você.** A sentence that addresses the reader uses *você* ("Seu diário está intacto", "Registre algumas
  doses"), as Spanish uses *tú* and French *tu*. Never *tu*, never *o senhor*.
- **Buttons, menu items and row labels are infinitives or noun phrases** ("Adicionar nota", "Registrar dose",
  "Horário de término"), the form Apple's Brazilian Portuguese uses.
- **Sentence case** ("Registro rápido", never "Registro Rápido"). Proper nouns keep their capitals.
- **The English voice carries over:** plain, anti-guilt, assumes competence. Piru is a reference, a record
  and a model. A translation never adds advice, a warning or a judgment the English lacks, and never drops
  a sentence the English has.
- **"Redução de danos" never appears**, as "harm reduction" never appears in English.
- **A label stays about as short as its English.** Rows, chips and buttons have the English width to fit in.

## Typography

- Quotation marks are `“ ”`; apostrophes are rare in Portuguese.
- No space before `:` `;` `!` `?`. A space before `%` is not used ("50%").
- Ellipsis is `…`, as in the English key.
- Decimal comma in numbers written into the text ("0,02 g"). Placeholders are left alone: the app formats
  those for the locale.
- Times are 24-hour. Hours and minutes abbreviate to `h` and `min`.

## Format rules

- A translation carries exactly the placeholders of its key (`%@`, `%lld`, `%.1f`, `%%`, …).
- When the Portuguese order differs from the English, **every** placeholder in that string takes its position:
  `%1$@`, `%2$lld`, … numbered by the English order.
- `**bold**` markers, line breaks and `^[… ](inflect: true)` markup are kept; the noun inside the inflection
  markup is the Portuguese singular (`^[%lld dose](inflect: true)`). Apple's automatic grammar agreement
  supports Brazilian Portuguese.
- Piru, skin names (Tsuki, Yuki, Gatsby, …), brand names, Face ID, Touch ID, iCloud, Dynamic Island and
  strings already in another language (emergency-number labels) are left as they are.
- Substance and class names use the Brazilian pharmacological form (cetamina, cafeína, paracetamol,
  benzodiazepínico).

## Glossary

| English | Portuguese |
|---|---|
| dose | dose |
| log (verb) | registrar |
| save | salvar |
| entry | registro |
| Quick Log | Registro rápido |
| Journal · Library · Tools · Insights · Search | Diário · Biblioteca · Ferramentas · Análises · Buscar |
| Settings | Ajustes |
| substance | substância |
| session | sessão |
| timeline | linha do tempo |
| half-life | meia-vida |
| onset | início dos efeitos (label: início) |
| come-up · peak · offset | subida · pico · descida |
| comedown | ressaca (do efeito) / descida |
| afterglow | afterglow |
| after-effects | efeitos residuais |
| baseline | linha de base |
| threshold | limiar |
| dose tiers: threshold, light, common, strong, heavy | limiar, leve, comum, forte, muito forte |
| redose | redose |
| route (of administration) | via (de administração) |
| insufflated | via nasal |
| tolerance | tolerância |
| steady state | estado de equilíbrio |
| clearance · bioavailability | depuração · biodisponibilidade |
| receptor · affinity · agonist · antagonist | receptor · afinidade · agonista · antagonista |
| reuptake inhibitor · releasing agent | inibidor da recaptação · agente liberador |
| stimulant · depressant · psychedelic · dissociative · deliriant · empathogen · opioid | estimulante · depressor · psicodélico · dissociativo · delirante · empatógeno · opioide |
| SSRI · SNRI · MAOI · CNS | ISRS · IRSN · IMAO · SNC |
| interaction | interação |
| meds · My Meds | remédios · Meus remédios |
| supplement | suplemento |
| tablet · capsule | comprimido · cápsula |
| inventory · in stock | estoque · em estoque |
| regimen | esquema |
| reminder | lembrete |
| check-in | check-in |
| skin | tema |
| favorite | favorito |
| backup | backup |
| passcode | código |
| Live Activity | Atividade ao Vivo |
| Lock Screen · Home Screen | Tela Bloqueada · Tela de Início |
| Apple Health | Saúde |
| overdose | overdose |
| emergency services | serviços de emergência |
| grapefruit | toranja |
| Not medical advice | Isto não é aconselhamento médico |
