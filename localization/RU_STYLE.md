# Russian (ru) — register and glossary

The Russian table is `localization/ru_translations.py` (English catalog key → Russian), applied by
`translate_catalog.py`. Every new line follows these rules.

## Register

- **Ты, not вы.** A sentence that addresses the reader uses informal *ты* ("Твой журнал цел", "Запиши
  несколько доз"), as Spanish uses *tú*, French *tu* and Chinese 你.
- **Buttons, menu items, titles and row labels are infinitives or noun phrases** ("Добавить заметку",
  "Записать дозу", "Время окончания").
- **Sentence case.** Russian has no title case; only proper nouns keep capitals.
- **The English voice carries over:** plain, anti-guilt, assumes competence. Piru is a reference, a record
  and a model. A translation never adds advice, a warning or a judgment the English lacks, and never drops
  a sentence the English has.
- **"Снижение вреда" never appears**, as "harm reduction" never appears in English.
- **A label stays about as short as its English.** Rows, chips and buttons have the English width to fit in.

## Typography

- Quotation marks are `« »`; nested quotes are `„ “`.
- Ellipsis is `…`, as in the English key. Em dash is `—` with a space on each side when it separates clauses.
- Decimal comma in numbers written into text ("0,02 г"). Placeholders are left alone: the app formats
  those for the locale.
- Times are 24-hour. Hours and minutes abbreviate to `ч` and `мин`.

## Format rules

- A translation carries exactly the placeholders of its key (`%@`, `%lld`, `%.1f`, `%%`, …).
- When the Russian order differs from the English, **every** placeholder in that string takes its position:
  `%1$@`, `%2$lld`, … numbered by the English order.
- `**bold**` markers, line breaks and `^[… ](inflect: true)` markup are kept; the noun inside the inflection
  markup is the Russian singular (`^[%lld доза](inflect: true)`).
- Piru, skin names (Tsuki, Yuki, Gatsby, …), brand names, Face ID, Touch ID, iCloud, Dynamic Island and
  strings already in another language (emergency-number labels) are left as they are.
- Substance and class names use the Russian pharmacological form (кетамин, кофеин, парацетамол,
  бензодиазепин).

## Glossary

| English | Russian |
|---|---|
| dose | доза |
| log (verb) | записать |
| save | сохранить |
| entry | запись |
| Quick Log | Быстрая запись |
| Journal · Library · Tools · Insights · Search | Журнал · Библиотека · Инструменты · Аналитика · Поиск |
| Settings | Настройки |
| substance | вещество |
| session | сессия |
| timeline | лента |
| half-life | период полувыведения |
| onset | начало действия |
| come-up · peak · offset | подъём · пик · спад |
| comedown | спад |
| afterglow | послесвечение |
| after-effects | остаточные эффекты |
| baseline | исходный уровень |
| threshold | порог |
| dose tiers: threshold, light, common, strong, heavy | пороговая, лёгкая, обычная, сильная, тяжёлая |
| redose | повторная доза |
| route (of administration) | способ (введения) |
| insufflated | интраназально |
| tolerance | толерантность |
| steady state | равновесная концентрация |
| clearance · bioavailability | клиренс · биодоступность |
| receptor · affinity · agonist · antagonist | рецептор · аффинность · агонист · антагонист |
| reuptake inhibitor · releasing agent | ингибитор обратного захвата · высвобождающий агент |
| stimulant · depressant · psychedelic · dissociative · deliriant · empathogen · opioid | стимулятор · депрессант · психоделик · диссоциатив · делириант · эмпатоген · опиоид |
| SSRI · SNRI · MAOI · CNS | СИОЗС · СИОЗСН · ИМАО · ЦНС |
| interaction | взаимодействие |
| meds · My Meds | препараты · Мои препараты |
| supplement | добавка |
| tablet · capsule | таблетка · капсула |
| inventory · in stock | запасы · в наличии |
| regimen | схема |
| reminder | напоминание |
| check-in | отметка |
| skin | тема |
| favorite | избранное |
| backup | резервная копия |
| passcode | код-пароль |
| Live Activity | Live Activity |
| Lock Screen · Home Screen | экран блокировки · главный экран |
| Apple Health | Apple Health |
| overdose | передозировка |
| emergency services | экстренные службы |
| grapefruit | грейпфрут |
| Not medical advice | Не является медицинской рекомендацией |
