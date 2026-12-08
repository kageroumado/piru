# Brazilian Portuguese (pt-BR) — register and glossary

The Brazilian Portuguese table is `localization/pt_br_translations.py` (English catalog key →
Portuguese), applied by `translate_catalog.py`. Every new line follows these rules.

## Register

- **Você, mostly unwritten.** A sentence that addresses the reader uses the *você* forms of the
  verb and *seu/sua* ("Seu diário está intacto", "Registre algumas doses"), as Spanish uses *tú*.
  Portuguese drops the subject freely, so *você* itself appears only where the sentence needs it.
  Never *tu*, *teu* or *vós*.
- **Buttons, menu items, titles and row labels are infinitives or noun phrases** ("Adicionar
  nota", "Registrar dose", "Hora de término"), the form Apple's Brazilian Portuguese uses.
- **Sentence case** ("Registro rápido", never "Registro Rápido"). Proper nouns and Apple's feature
  names keep their capitals (Tela Bloqueada, Tela de Início, Atividade ao Vivo).
- **The English voice carries over:** plain, anti-guilt, assumes competence. Piru is a reference,
  a record and a model. A translation never adds advice, a warning or a judgment the English
  lacks, and never drops a sentence the English has.
- **"Redução de danos" never appears**, as "harm reduction" never appears in English.
- **Write Portuguese, not English in Portuguese words.** Rebuild the sentence in Brazilian order
  instead of following the English word by word; prefer the everyday word a Brazilian reader
  would use over a calque ("fazer sentido", "endereçar um problema" and "performar" are out).
- **A label stays about as short as its English.** Rows, chips and buttons have the English
  width to fit in; pick the shorter of two correct forms.
- **Slang where the English is slang.** The English names a dose's arc and its aftermath in scene
  words (come-up, comedown, crash, trip, wired), and the Portuguese answers with the words a
  Brazilian uses for them (subida, ressaca, baque, trip, elétrico), not clinical ones. Warnings,
  emergency copy and pharmacology stay plain, as they are in English.

## Typography

- Quotation marks are `“ ”`, and `‘ ’` inside them.
- No space before `:` `;` `!` `?` or `%`.
- Ellipsis is `…`, as in the English key.
- Decimal comma and thousands point in numbers written into the text ("0,02 g", "1.000").
  Placeholders are left alone: the app formats those for the locale.
- Times are 24-hour. Hours and minutes abbreviate to `h` and `min`.
- A dash stays only where the English has one and Portuguese reads well with it; a comma, colon or
  parentheses usually reads better.

## Format rules

- A translation carries exactly the placeholders of its key (`%@`, `%lld`, `%.1f`, `%%`, …).
- When the Portuguese order differs from the English, **every** placeholder in that string takes
  its position: `%1$@`, `%2$lld`, … numbered by the English order.
- `**bold**` markers, line breaks and `^[… ](inflect: true)` markup are kept; the noun inside the
  inflection markup is the Portuguese singular (`^[%lld dose](inflect: true)`).
- Piru, skin names (Tsuki, Yuki, Gatsby, …), brand names, Face ID, Touch ID, iCloud, Dynamic
  Island, Apple Watch and strings already in another language (emergency-number labels) are left
  as they are.
- Substance and class names use the Brazilian pharmacological form, the DCB (cetamina, cafeína,
  paracetamol, anfetamina, benzodiazepínico). Code names (MDMA, LSD, 2C-B) stay as they are.

## Glossary

| English | Portuguese (Brazil) |
|---|---|
| dose | dose (feminine) |
| log (verb) · logged | registrar · registrado |
| log, entry (noun) | registro |
| save · delete · remove · edit | salvar · apagar · remover · editar |
| Done · Cancel | OK · Cancelar |
| Quick Log | Registro rápido |
| Journal · Library · Tools · Insights · Search | Diário · Biblioteca · Ferramentas · Análises · Buscar |
| Settings | Ajustes |
| substance | substância |
| session | sessão |
| timeline | linha do tempo |
| half-life | meia-vida |
| onset | início dos efeitos (label: início) |
| come-up · peak · offset | subida · pico · descida |
| afterglow (the phase after offset, for every substance) | pós |
| comedown | ressaca (state chip: de ressaca) |
| crash | baque |
| after-effects | efeitos residuais |
| trip · trip report | trip (feminine) · relato de trip |
| high (the state) · a dose hits harder | chapado · bate mais forte |
| Effect readouts: Euphoric · Good · Mild · Comedown | Eufórico · Bem · Suave · De ressaca |
| Effect readouts: Wired · Driven · Flat · Sedated | Elétrico · Disposto · Estável · Sedado |
| headspace · spacey · foggy | vibe · fora do ar · cabeça nublada |
| next-day grogginess | moleza no dia seguinte |
| jaw clenching · something to chew | travar o maxilar · algo para mascar |
| strain (cannabis) | genética |
| nudges (hydration, wind-down, check-in prompts) | avisos de bem-estar |
| baseline | linha de base |
| dose tiers: threshold, light, common, strong, heavy | limiar, leve, comum, forte, muito forte |
| redose | redose (noun), redosar (verb) |
| route (of administration) | via (de administração) |
| insufflated · smoked · vaporized | intranasal · fumado · vaporizado |
| tolerance | tolerância |
| steady state | estado de equilíbrio |
| clearance · bioavailability | depuração · biodisponibilidade |
| receptor · affinity · agonist · antagonist | receptor · afinidade · agonista · antagonista |
| reuptake inhibitor · releasing agent | inibidor da recaptação · agente liberador |
| stimulant · depressant · psychedelic · dissociative · deliriant · empathogen · opioid | estimulante · depressor · psicodélico · dissociativo · delirante · empatógeno · opioide |
| SSRI · SNRI · MAOI · CNS | ISRS · IRSN · IMAO · SNC |
| interaction | interação |
| med · meds · My Meds | medicamento · medicamentos · Meus medicamentos |
| Quiet (a med that stays out of the Journal) | Silencioso |
| supplement | suplemento |
| tablet · capsule | comprimido · cápsula |
| inventory · in stock | estoque · em estoque |
| regimen | esquema |
| due · taken · skipped | pendente · tomado · pulado |
| reminder | lembrete |
| check-in | check-in |
| skin | tema |
| favorite | favorito |
| profile | perfil |
| tab | aba |
| share | compartilhar |
| backup · restore | backup · restaurar |
| passphrase · passcode | frase-senha · código |
| encrypted | criptografado |
| model · modeled · estimate | modelo · modelado · estimativa |
| Effect Estimates | Estimativas de efeito |
| In Your Body | No seu corpo |
| body load | carga corporal |
| stores (dopamine vesicle stores) | reservas |
| Live Activity | Atividade ao Vivo |
| Lock Screen · Home Screen | Tela Bloqueada · Tela de Início |
| Apple Health | Saúde (the app) |
| widget | widget |
| overdose | overdose |
| emergency services | serviços de emergência |
| grapefruit | toranja |
| Not medical advice | Não é orientação médica |
