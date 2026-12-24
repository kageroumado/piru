# Korean (ko) translation style guide

The register and glossary behind `localization/ko_translations.py`. Every entry in
that table follows these rules, and a new one should too.

## Register

| Kind of string | Form | Example |
|---|---|---|
| Buttons, labels, tabs | noun | 추가 · 취소 · 저장 · 삭제 · 완료 · 수정 · 닫기 · 발현 · 정점 |
| Statements, warnings, errors | 합니다체 (formal polite) | 복용량은 기록되지 않았습니다. · 이 백업은 이 버전의 Piru가 읽지 못하는 형식입니다. |
| Instructions and invitations | -하세요 | 메스꺼우면 옆으로 누우세요. · 믿는 사람과 이야기하세요. |
| Numbers and units | no space between number and counter; a space before a unit | 3시간 · 15분 · 2일마다 · 500 mg |
| Quotation | Korean “ ” | “요즘 어때요?” · “다시 묻기” |

- Plain 반말 (casual speech) is never used.
- Piru's house voice carries over: a record and a model, never advice. The phrase
  "위해 감소" (harm reduction) is never written — it implies the reader is guilty of
  something; the English sentence is unpacked instead.
- A sentence that says the app is not medical advice keeps saying it:
  "의학적 조언이 아닙니다."
- Punctuation follows the source; Korean sentences end in a period, labels do not.

## Glossary

| English | Korean | Note |
|---|---|---|
| dose / dosage | 복용량 | KJournal's corrected term |
| dose (v.) / log | 기록하다 | |
| entry | 기록 | counted as "기록 N개" |
| session | 세션 | |
| experience | 경험 | |
| journal | 저널 | |
| substance | 물질 | |
| library | 라이브러리 | |
| timeline | 타임라인 | |
| onset / come-up / peak / offset / afterglow | 발현 / 상승 / 정점 / 감소 / 잔여 효과 | KJournal's final wording |
| total | 총 지속 시간 | |
| half-life | 반감기 | |
| redose | 재복용 | |
| tolerance | 내성 | |
| cross-tolerance | 교차 내성 | |
| withdrawal | 금단 | |
| interaction | 상호작용 | |
| combination | 조합 | |
| check-in | 체크인 | |
| comedown | 다운 | |
| adherence | 복약 이행 | |
| regimen | 복용 요법 | |
| route | 투여 경로 | |
| oral / sublingual / buccal / intranasal / insufflated / smoked / inhaled / rectal / transdermal / subcutaneous / intramuscular / intravenous | 경구 / 설하 / 볼 점막 / 비강 / 비강 흡입 / 흡연 / 흡입 / 직장 / 경피 / 피하주사 / 근육주사 / 정맥주사 | |
| med / medication | 약 | |
| supplement | 보충제 | |
| inventory / stock | 재고 | |
| skin (UI theme) | 테마 | app appearance |
| tablet / pill / capsule | 정제 / 알약 / 캡슐 | |
| vial / reconstitution | 바이알 / 재구성 | |
| agonist / antagonist / modulator | 작용제 / 길항제 / 조절제 | |
| receptor | 수용체 | |
| potency / binding affinity | 효력 / 결합 친화도 | |
| CNS depressant | 중추신경 억제제 | |
| opioid | 오피오이드 | |
| settings | 설정 | |
| Not medical advice | 의학적 조언이 아닙니다 | |

Pharmacological abbreviations stay in Latin script: SSRI, SNRI, MAOI, CYP2D6,
GABA-A, NMDA, 5-HT2A.

## Format specifiers

- `%@`, `%lld` and `%%` keep the source's count and order.
- A string whose argument order has to change for Korean word order switches to
  the positional `%1$@`, `%2$lld` form.
- Korean has no plural inflection, so an inflection mark such as
  `^[%lld dose](inflect: true)` is dropped from the value and written
  "복용 %lld회".
- A `%@` the English uses as a plural suffix ("%lld interaction%@ detected") has
  nothing to attach to in Korean and is dropped from the value.
- A noun whose Korean particle depends on the argument is written with both
  forms, as the table already does: "%@은(는)", "%@을(를)".

## Sample

| English | Korean |
|---|---|
| Add | 추가 |
| Done | 완료 |
| Quick Log | 빠른 기록 |
| Journal | 저널 |
| Onset | 발현 |
| Peak | 정점 |
| Offset | 감소 |
| Afterglow | 잔여 효과 |
| Cross-tolerance | 교차 내성 |
| Threshold / Light / Common / Strong / Heavy | 역치 / 낮음 / 보통 / 강함 / 매우 강함 |
| Dose & Duration | 복용량 및 지속 시간 |
| Tolerance is shared by receptor, not by name | 내성은 이름이 아니라 수용체를 따라 공유됩니다 |
| This curve is an estimate, not a measurement | 이 곡선은 측정치가 아니라 추정치입니다 |
| A reminder to have some water if you can. | 가능하면 물을 좀 마시라는 알림입니다. |
| After a break or in a new setting, tolerance drops. A dose that felt fine before can stop your breathing. | 휴지기를 가졌거나 새 환경에 있으면 내성이 떨어집니다. 예전엔 괜찮던 복용량이 호흡을 멈추게 할 수 있습니다. |
| If someone is hard to wake or breathing slowly, call emergency services. | 누군가 깨우기 어렵거나 호흡이 느리다면 응급 서비스에 연락하세요. |
| A record and a model, not medical advice. | 기록이자 모델이며, 의학적 조언이 아닙니다. |
| You don't have to do this alone. Help is one tap away. | 혼자 할 필요 없습니다. 도움은 한 번의 탭 거리에 있습니다. |
| What's happening | 무슨 일이 일어나는지 |
| Nothing active now | 지금 활성인 것 없음 |
| Due now | 지금 복용 |
| Restock · %@ | 재입고 · %@ |
| Range: %@ – %@ %@ | 범위: %@ – %@ %@ |
| Both active %@–%@ (%@ overlap) | 둘 다 활성 %@–%@ (겹침 %@) |

## What stays in English

Strings that are only numbers or symbols (`%@`, `·`, `--`), units (`mg`, `mL`,
`bpm`), chemistry abbreviations (`Cmax`, `LogP`, `SMILES`), the names of crisis
and poison-control services abroad (`Samaritans`, `Giftnotruf`, `Línea de la
Vida`), and data-source domains keep their source spelling. Every key in the four
catalogs carries a Korean entry; the ones above simply carry the English text
unchanged.

## Substance names

- A substance that KJournal's Korean substance list names gets that name:
  디펜히드라민, 카페인, 케타민, 알프라졸람. The titles are the `ko` fields of
  `data/curated/localized-names.json`, built into the bundled database's
  `localized_names`.
- A substance KJournal's list does not name takes the name the Ministry of Food
  and Drug Safety gives its ingredient, which is not always a plain
  transliteration: 포수클로랄 (chloral hydrate), 아플로쿠알론 (afloqualone),
  아미로라이드 (amiloride), 에트클로르비놀 (ethchlorvynol).
- A plant is named as Korean names the plant, not the compound: 노루궁뎅이버섯
  (Lion's Mane), 영지버섯 (Reishi), 은행잎 (Ginkgo), 원지 (Polygala tenuifolia).
- Research chemicals and code names with no established Korean spelling (2C-B,
  MDMA, LSD, 1cP-LSD) keep their Latin spelling, as KJournal does. So do the
  cannabinoid abbreviations (THC, CBD, CBG, CBN, CBC, CBDV) and a research
  chemical Korean drug scheduling has no Hangul name for.
- A plant and its compound are told apart: Cannabis is 대마, THC stays THC,
  Psilocybin is 실로시빈, Psilocybin mushrooms are 실로시빈 버섯.
- The app's substance prose and dose tables are still English. That is untranslated,
  not missing: the bundled database carries English prose only. The exception is the
  pharmacology card's mechanism of action text: its reviewed Korean lives in
  `localization/ko_moa_translations.py` (`KO_MOA`) and is written into
  `Piru/MechanismOfAction.xcstrings` as the catalog's `ko` rows. Keep mechanistic
  uncertainty, units, receptor labels and identifiers faithful to the English.
