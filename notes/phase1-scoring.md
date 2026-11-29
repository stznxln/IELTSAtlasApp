# Phase 1 — Scoring, explanations, timer, suite mode, word limits

Source: official release **v0.6.3.2** of `sallowayma-git/IELTS-practice`, unpacked read-only at
`/tmp/ielts-zip` (28 MB). All findings verified against the real code with grep / Python /
Node (the answer-match core was executed in Node to confirm edge cases).
Do not treat this file as a spec for the web UI — it is the archaeology the native rebuild
re-implements. Key files:

- Scoring engine: `/tmp/ielts-zip/js/bundles/reading-page.bundle.js`
- `js/utils/answerMatchCore.js` — `normalizeToken`, `splitAnswerTokens`,
`areTokensEquivalent`, `compareTokenSets`, `compareAnswers` (exported as `window.AnswerMatchCore`)
- `js/utils/answerSanitizer.js` — `normalizeValue`, `normalizeValueList`
- `js/runtime/unifiedReadingPage.js` — `collectAnswers`, `getTextualAnswer`,
`getDropzoneAnswer`, `getCheckboxAnswers`, `canonicalizeAnswerToken`, `compareAnswers`
(wrapper), `isCheckboxMultiChoiceGroup`, `resolveSplitMultiChoiceSelection`,
`questionWeight`, `buildResultsFromAnswers`, `buildQuestionTypeMap`,
`inferReadingQuestionTypeFromGroup`, `normalizeReadingQuestionType`
- `js/services/readingTiming.js` — per-question foreground-time attribution (NOT the countdown)
- `js/runtime/readingTimingController.js` — timing controller (pause/freeze)
- `js/utils/practiceTimerPreferences.js` — timer preference defaults
- Suite: `/tmp/ielts-zip/js/bundles/session.bundle.js`, section `js/app/suitePracticeMixin.js`
(`startSuitePractice`, `_launchSuiteSessionFromSequence`, `_normalizeSuiteResult`,
`finalizeSuiteRecord`, `aggregateScores`, `_syncSuiteTimerFromPayload`,
`_computeSuiteElapsedSeconds`, `_deriveSuiteExamElapsedSeconds`)
- Exam data: `/tmp/ielts-zip/assets/generated/reading-exams/*.js` (239 files),
`manifest.js`; explanations: `/tmp/ielts-zip/assets/generated/reading-explanations/*.js`
(238 files — see §2).
- The generated `reading-practice-unified.html` is only a shell (3 `<script>` tags); it
contains no scoring logic of its own.

Dataset totals (parsed all 239 exam files): **660 question groups, 3,209 questions**.
Group `kind` values in the data (the only per-group type field; `questionType` is absent
— `null` in all 660 groups):

| kind | groups | kind | groups |
|---|---|---|---|
| `matching` | 113 | `single_choice` | 85 |
| `summary_completion` | 92 | `true_false_not_given` | 83 |
| `table_completion` | 68 | `sentence_completion` | 67 |
| `yes_no_not_given` | 50 | `multi_choice` | 46 |
| `short_answer` | 37 | `diagram_completion` | 12 |
| `notes_completion` | 3 | `flow_chart_completion` | 2 |
| `classification` | 1 | `multiple_choice` | 1 |

---

## 1. Scoring

### 1.1 The single shared engine (all types)

There is **one** comparison path for every question type. `buildResultsFromAnswers(dataset, answers)`
in `unifiedReadingPage.js` iterates `dataset.questionOrder`, looks each `questionId` up in
`dataset.answerKey`, and calls `compareAnswers(userAnswer, correctAnswer)` — except for the
two multi-choice special cases in §1.3. There is **no per-type comparison function** anywhere
in the bundle: no `if (type === 'summary-completion') …` branch exists in scoring. The
"type" only affects (a) which DOM control collects the answer (§1.2) and (b) the
`questionTypePerformance` statistics label (§1.4). All normalisation below therefore applies
to every type identically.

**Collection** (`collectAnswers`): per `questionId`, in priority order —
1. shared checkbox group (`getCheckboxAnswers`, `input[type=checkbox]`), sorted A–Z;
2. radio group (`input[type=radio][name=<qid>]`, checked value, trimmed);
3. dropzone (`getDropzoneAnswer`: `dropzone.dataset.answerValue`, else the dropped items'
`normalizeDragValue`, joined with `', '`);
4. text field (`getTextualAnswer`: `String(field.value).trim()`; if several fields match the
id's aliases, returns an **array** of their values).

**Normalisation** — `normalizeToken` (`answerMatchCore.js`), applied to both sides:

```js
String(value)
.replace(/[“”]/g, '"').replace(/[‘’]/g, "'") // curly quotes -> straight
.replace(/[‐‑‒–—]/g, '-') // all dash variants -> hyphen
.replace(/\s+/g, ' ').trim() // collapse whitespace, trim
.replace(/^[\s"'`()[\]{}<>.,;:!?]+|[\s"'`()[\]{}<>.,;:!?]+$/g, ''); // strip edge punctuation
```

Then, case-insensitively:
- **Boolean synonyms** → canonical `'true'` / `'false'`:
`true/t/yes/y → true`; `false/f/no/n → false`.
Consequence: `YES` ≡ `TRUE`, `NO` ≡ `FALSE` (verified in Node). This also rescues the
data quirk that 5 `yes_no_not_given` answers are stored as `TRUE`/`FALSE` and 7 YNNG
radio groups offer `TRUE`/`FALSE` as option values — they still score correctly.
⚠️ But `N` → `'false'`, so typing `N` for NOT GIVEN is scored **wrong**; `NG` is the
working abbreviation.
- **Not-given synonyms** → `'not given'`: `ng`, `notgiven`, `not-given`.
- A **single letter** is upper-cased (`a` → `A`); a leading `X.` / `X)` + space is reduced
to the letter (`"B. …"` → `B`). `(B)` → `B` (edge punctuation stripped).
- Otherwise the token is returned as-is (case preserved at this stage).

**Equivalence** — `areTokensEquivalent(left, right)`:
1. `normalizeToken` both sides; if exactly equal → correct.
2. If **either** side is a single letter `A–Z` and they differ → **false, no fallback**.
(A letter never loosely matches a word.)
3. Otherwise compare `normalizeLooseToken` = lower-cased, `[^a-z0-9]` stripped.
So hyphens, spaces, commas, `%`, apostrophes and case are all ignored in the fallback:
`up-and-down` ≡ `up and down`; `waterproof-cloth` ≡ `waterproof cloth`;
`60,000` ≡ `60000` ≡ `60 000`; `95%` ≡ `95`. Verified in Node.

**Token splitting** — `splitAnswerTokens(value)`:
- Arrays are mapped element-wise through `normalizeToken`.
- A string of **single letters separated by `,` `/` `;` `，` `、`** (e.g. `C, E, G`) or by
spaces (`C E G`) splits into one token per letter.
- Anything else is **one token** — notably `'4/four'` stays one token `'4/four'`
(see the data bug in §1.5). In the `unifiedReadingPage.js` wrapper's own
`splitAnswerTokens`, a string containing `,` is split on commas (`'a, b'` → `['a','b']`).

**Comparison** — `compareAnswers(userAnswer, correctAnswer)` (`answerMatchCore.js`):
- `expected = splitAnswerTokens(correctAnswer)`, `actual = splitAnswerTokens(userAnswer)`.
- Both empty → returns **`null`** (not false). Either side empty → `false`.
(In practice the key is never empty, so a blank answer is `false` = wrong.)
- If `correctAnswer` is an **array**:
- user gave 1 token → correct if it matches **any** element (`expected.some(...)`).
This is how alternative answers work (see §1.5).
- user gave >1 token → order-insensitive **set equality** (`compareTokenSets`: same
length, every token has an equivalent). No partial credit here.
- If either side has >1 token (non-array key, e.g. user typed `C, E`) → set equality.
- Otherwise single-token `areTokensEquivalent`.
- Special case: expected is a single letter `A–Z` and the user typed a longer string
starting with that letter + space (`"A …"`) → the leading letter is used.

**Case sensitivity: effectively none** (exact match is case-sensitive only as a first step;
the loose fallback lower-cases). **Whitespace: trimmed and collapsed.** **Numbers: digits
only — there is NO number↔word map anywhere** (searched all bundles for `five`/`four`/
`numberWords`/`wordToNumber`: zero hits). Verified: `'5'` vs `'five'` → false,
`'1 mile'` vs `'one mile'` → false, `'93'` vs `'ninety-three'` → false.
**Spelling: no fuzzy/typo tolerance** — `'stabilise'` vs `'stabilize'` → false,
`'29 centimetres'` vs `'29 centimeters'` → false, `'pneumatic tyre'` vs `'pneumatic tire'`
→ false. (The `spellingErrorCollector` in the bundles only harvests wrong *listening*
fill-in words into vocabulary lists; it does not affect reading scores.)

**Partial credit:** only in the two multi-choice paths (§1.3). Every other question is
binary: `weight = 1`, `partialCorrectCount = isCorrect? 1: 0`. Total score in
`buildResultsFromAnswers` is `correctCount / totalQuestions` where both sums use weights;
`scoreInfo = { correct, total, totalQuestions, accuracy, percentage: Math.round(accuracy*100),
details, source: 'unified_reading_page'}`. **No IELTS band conversion exists anywhere**
in `reading-page` / `session` / `practice` bundles (grep for `band`: only false positives
like `abandoned`). Raw correct/total + percentage is all the app computes.

### 1.2 Input primitive per type (what the user actually interacts with)

Measured from `bodyHtml` across all 239 exams (a group can contain several primitives):

| Requested type | Data `kind`(s) | Input primitive | Answer-key shape |
|---|---|---|---|
| heading-matching | `matching` (35 groups contain `list of headings` / `headings-pool`) | drag heading card → paragraph dropzone; key is a roman numeral (`viii`, `iv`, …) | string, lower-case roman |
| matching-features | `matching` (bulk of the 113) | drag option → dropzone; key is a letter `A–G` | string, single letter |
| table-completion | `table_completion` (68) | text `<input>` in table cells (68/68 have inputs); 57/68 groups also contain radios — those are the mislabelled matching-information groups, see §1.4 | string (word/number) — but the mislabelled groups have letter keys |
| true-false-not-given | `true_false_not_given` (83) | radio `TRUE / FALSE / NOT GIVEN` (also lower-case/`True` variants in a few files) | string: `TRUE` 165, `FALSE` 160, `NOT GIVEN` 122, plus lower-case variants (`true` 12, `false` 10, `not given` 7, `False` 2, `True` 1, `Not Given` 1) |
| multiple-choice | `single_choice` (85), `multi_choice` (46), `multiple_choice` (1) | radio for single-answer; **checkbox** for choose-2/choose-3 (45/46 `multi_choice` groups) | string letter, or array (see §1.3) |
| yes-no-not-given | `yes_no_not_given` (50) | radio `YES / NO / NOT GIVEN` (a few groups offer `TRUE/FALSE`) | string: `YES` 77, `NO` 65, `NOT GIVEN` 66, lower-case variants 23, plus `TRUE` 3 / `FALSE` 2 (harmless, §1.1) |
| summary-completion | `summary_completion` (92) | text `<input>` (78/92; rest use dropzones) | string, or 1–2-element array of alternatives |
| note-completion | `notes_completion` (3 groups only) | text `<input>` | string (one word) |
| matching-information | *no dedicated kind* — lives inside `matching` (12 groups: `Which paragraph contains…`) and inside `table_completion` / `single_choice` (see §1.4) | dropzone (matching) or radio `A–G` (table/single_choice) | string letter |
| short-answer | `short_answer` (37) | text `<input>` (15), dropzone (10), radio (1) — mixed | string, or array of alternatives |
| sentence-completion | `sentence_completion` (67) | text `<input>` (67/67) | string, or array of alternatives |
| matching-sentence-endings | *no dedicated kind* — 18 groups contain `sentence ending(s)` / `correct ending` in `bodyHtml`, spread over kinds `single_choice`, `sentence_completion`, `short_answer`, `matching` | radio (choose the ending letter) or text input, depending on the host kind | string letter (radio groups) or string word(s) (text groups) |
| diagram-labelling | `diagram_completion` (12) — only the 4 whose text says "diagram", see §1.4 | text `<input>` (12/12) | string (word/number) |
| flow-chart | `flow_chart_completion` (2) + 8 of the 12 `diagram_completion` groups (text says "Complete the flow-chart below") | text `<input>` | string (word/number) |
| classification | `classification` (1 group, `p1-low-127`, q1–q6) | drag option → dropzone, `allowOptionReuse: true` | string letter `A–D` (A ambergris only / B amber only / C both / D neither) |

Multi-blank ordering: **not a concept in this data model** — every blank is its own
`questionId` (`q7`…`q13`) with its own key, scored independently. A user answer is never
compared as an ordered list of blanks. (The only order-sensitive thing is the *set*
comparison for multi-choice, which is explicitly order-insensitive.)

Dropzone quirk: on replay, `applyDropzoneAnswer` uses only `splitAnswerTokens(rawValue)[0]`
(first token); live, `getDropzoneAnswer` joins all dropped items with `', '`, so dropping
two cards into one zone yields two tokens → set comparison against a 1-token key → wrong.

### 1.3 Multiple-choice — the only branching scoring

`buildResultsFromAnswers` distinguishes two shapes (both require
`kind === 'multi_choice' || kind === 'multiple_choice'` **and** `bodyHtml` containing
`type="checkbox"` — `isCheckboxMultiChoiceGroup`; a `multi_choice` group whose HTML uses
radios is treated as ordinary single-answer questions):

1. **Shared checkbox set, one key per question ("split" multi-choice)** — e.g.
`p1-high-118` q11–q13, keys `C`, `D`, `E`, user picks 3 letters from A–F in one
checkbox group. `collectAnswers` assigns the *same sorted array* to every `questionId`
in the group; `resolveSplitMultiChoiceSelection` then:
- pools all selected tokens across the group, de-duplicated, sorted;
- **over-selection zeroes the whole group**: if the user selected more tokens than
there are expected answers (e.g. all of A–E for a choose-2), `isCorrect = false` for
every question in the group ("防止通过多选选项刷满分");
- otherwise greedily matches each expected token to a selected token (first match
wins), unmatched questions get leftover tokens; per question `isCorrect` = its
assigned token equivalently matches its key; `weight = 1` per question.
- `hasAnswer` for such a group requires selecting at least as many tokens as expected.
2. **Single question, array key** — e.g. `p2-low-219` q12 key `['A','D','E']`
(one `questionId`, one checkbox group). `questionWeight` returns `expected.length`
(3), `partialCorrectCount` = number of expected tokens the user selected, `isCorrect`
only if the selected set equals the expected set exactly (same size, all matched).
**This is the only partial credit in the whole app.**
The review row shows the full selected set so partial credit stays inspectable.

For ordinary single-answer multiple-choice (radio, `single_choice`, one letter key) the
generic `compareAnswers` applies; a single letter is strict (§1.1 rule 2).

### 1.4 The question-type label is unreliable — do not trust it for scoring or stats

`buildQuestionTypeMap` → `inferReadingQuestionTypeFromGroup(group)`:

```js
explicitType = normalizeReadingQuestionType(group.questionType || group.kind || group.type);
if (explicitType!== 'other') return explicitType; // explicit kind wins, no text check
// else fall through to regexes over leadHtml + bodyHtml text
```

`normalizeReadingQuestionType` knows only these names (plus aliases, e.g.
`matching → matching-features`, `tfng → true-false-not-given`, `flowchart → flow-chart`):
`heading-matching, true-false-not-given, yes-no-not-given, multiple-choice,
summary-completion, sentence-completion, short-answer, diagram-labelling, flow-chart,
table-completion, matching-information, matching-features, matching-people-ideas, other`.
Anything else → `'other'` → text inference. A Python port of the inference run over all
660 groups gives this cross-tab (`kind → inferred performance label`):

| kind | inferred label(s) |
|---|---|
| `matching` (113) | **all 113 → `matching-features`** (alias `matching → matching-features` short-circuits; heading / information / features are never distinguished) |
| `single_choice` (85) | `multiple-choice` 69, `matching-features` 6, `matching-people-ideas` 4, `sentence-completion` 3, `matching-information` 2, `other` 1 |
| `multi_choice` (46) | `other` 45, `multiple-choice` 1 ("Choose THREE letters" matches none of the inference regexes) |
| `table_completion` (68) | **all 68 → `table-completion`** even though ≥1 group is really matching-information (`p1-high-110`: "Which paragraph contains the following information?", radio A–G) |
| `diagram_completion` (12) | `flow-chart` 8, `diagram-labelling` 4 (decided purely by whether the text says "flow-chart") |
| `flow_chart_completion` (2) | `flow-chart` 2 |
| `sentence_completion` (67) | `sentence-completion` 67 |
| `summary_completion` (92) | `summary-completion` 92 |
| `short_answer` (37) | `short-answer` 37 |
| `true_false_not_given` (83) | `true-false-not-given` 83 |
| `yes_no_not_given` (50) | `yes-no-not-given` 50 |
| `notes_completion` (3) | **`other` 3** ("Complete the notes below" matches no inference regex) |
| `classification` (1) | `matching-features` 1 ("Classify the following…" matches the matching-features regex) |
| `multiple_choice` (1) | `multiple-choice` 1 |

Consequences for the rebuild: **derive the displayed type from the instruction text /
input primitive, not from `kind` and not from the upstream `questionTypePerformance`
labels.** The scoring itself is unaffected (single engine), but per-type accuracy stats in
the upstream app are mislabelled for `matching` (all lumped as matching-features),
`multi_choice` (nearly all `other`), `notes_completion` (`other`), `diagram_completion`
(mostly `flow-chart`), and the sentence-endings groups (split across `multiple-choice`,
`sentence-completion`, `short-answer`, `matching-features` depending on host kind).

### 1.5 Alternative answers in the data

- **Arrays** are the only alternative-answer mechanism: 31 of 3,209 keys are arrays.
- Multi-element arrays are *alternatives* for text types, e.g.
`p1-high-171` q12 `['ring', 'gold ring']`, q13 `['museum', 'modern museum']`;
`p1-medium-119` q9 `['60,000', '60000', '60 000']`;
`p2-high-250` q12 `['one mile', '1 mile']` — note this is the *only* place a
number-word equivalence exists, and it is data, not code;
`p3-high-156` q1 `['hammer', 'hammer bone']`; `p2-low-75` q12 `['defects', 'abnormalities']`.
- Single-element arrays (e.g. all of `p3-high-181` q7–q14, `p3-low-54` q6–q14) behave
as one alternative.
- Multi-element arrays on `multi_choice` are **not** alternatives but the expected
*set* (§1.3 case 2): `p1-medium-57` q11 `['C','E','G']`, `p3-low-219` q12 `['A','D','E']`.
The code tells them apart only by group kind + checkbox HTML.
- **`/` and `|` are NOT separators**: zero keys contain `|`; exactly one key contains `/`:
`p1-low-34` q11 = `'4/four'` (sentence_completion). Verified by executing the real
`compareAnswers` in Node: `'4'` vs `'4/four'` → **false**, `'four'` vs `'4/four'` →
**false**. This question can never be answered correctly in the upstream app — a data
bug the rebuild should fix (split into `['4', 'four']`), not reproduce.
- No other key contains a comma except thousands separators (`20,000`, `60,000`), which
the loose comparison handles anyway.

### 1.6 Per-type scoring summary (requested 15 types)

| # | Type | Check | Case / ws | Alternatives | Number/word | Partial credit |
|---|---|---|---|---|---|---|
| 1 | heading-matching | generic `compareAnswers`, dropzone roman numeral vs key | insensitive / trimmed | array keys only (none seen for headings) | n/a | none |
| 2 | matching-features | generic, dropzone letter vs key | insensitive | array keys only | n/a | none |
| 3 | table-completion | generic, text input vs key | insensitive / trimmed; loose punctuation-insensitive | array keys (e.g. `p3-low-54` q8 `['freshwater pike','pike']`) | digits only; `60,000`≡`60000` | none |
| 4 | true-false-not-given | generic, radio vs key; `T/t/YES/Y` ≡ `TRUE`, `F/f/NO/N` ≡ `FALSE`, `NG` ≡ `NOT GIVEN` | insensitive | n/a (key is one of 3 values) | n/a | none |
| 5 | multiple-choice | generic for radio; §1.3 split/set logic for checkbox groups | insensitive; single letters strict | n/a | n/a | **only here**: single-key array key gives per-token partial credit; split groups are 1/0 per question with whole-group zero on over-selection |
| 6 | yes-no-not-given | generic, radio vs key; synonyms collapse `YES`≡`TRUE`, `NO`≡`FALSE` | insensitive | n/a | n/a | none |
| 7 | summary-completion | generic, text input vs key | insensitive / trimmed; loose fallback | array keys (e.g. `p3-high-181` q7 `['forest fruit','fruit']`) | digits only | none |
| 8 | note-completion | generic, text input vs key (same as summary; type label is `other`, §1.4) | insensitive | none seen (3 groups, all string keys) | digits only | none |
| 9 | matching-information | generic, dropzone or radio letter vs key | insensitive | none seen | n/a | none |
| 10 | short-answer | generic, text input (sometimes dropzone/radio) vs key | insensitive / trimmed; loose fallback | array keys (e.g. `['ring','gold ring']`) | digits only; `'4/four'` bug (§1.5) | none |
| 11 | sentence-completion | generic, text input vs key | insensitive / trimmed; loose fallback | array keys (e.g. `['60,000','60000','60 000']`, `['defects','abnormalities']`) | digits only | none |
| 12 | matching-sentence-endings | **UNKNOWN as a distinct check — no dedicated code or kind exists.** Scored by whichever host kind's path applies (radio letter via generic compare, or text input via generic compare); 18 groups found by text search, kinds `single_choice`/`sentence_completion`/`short_answer`/`matching`. The inference regex maps text-matched ones to `sentence-completion`, but `matching`-kind ones stay `matching-features`. | (same generic rules as host) | — | — | none known |
| 13 | diagram-labelling | generic, text input vs key | insensitive / trimmed; loose fallback | array keys (e.g. `p3-high-156` q1 `['hammer','hammer bone']`) | digits only (`296`, `93` are digit keys) | none |
| 14 | flow-chart | generic, text input vs key — **identical code path to diagram-labelling**; the two are distinguished only by instruction text, not by any scoring branch | insensitive | array keys (single-element arrays seen) | digits only | none |
| 15 | classification | generic, dropzone letter `A–D` vs key; `allowOptionReuse: true` (options reusable across the 6 questions) | insensitive | none seen | n/a | none |

**UNKNOWN / not found:** (a) any distinct check for matching-sentence-endings (no kind,
no inference branch, no scoring branch — it is purely a text pattern in `bodyHtml`);
(b) any distinct check for note-completion beyond the generic text path (its label is
`other`); (c) any per-type word-limit or ordering rule (see §5 — none exists);
(d) any band-score mapping (none exists).

---

## 2. Explanations

Wrapper: `__READING_EXPLANATION_DATA__.register("<examId>", {...})`, one file per exam in
`assets/generated/reading-explanations/`. **238 of 239 exams have a file; `p3-low-240`
has none.** `schemaVersion: "ReadingExplanationV1"` in all 238.

### 2.1 Exact top-level shape

```json
{
"schemaVersion": "ReadingExplanationV1",
"examId": "p1-high-01",
"meta": {
"examId": "p1-high-01",
"title": "A Brief History of Tea 茶叶简史",
"category": "P1",
"sourceDoc": "P1 1-32之_副本.md",
"noteType": "总结",
"matchedTitle": "A Brief History of Tea 茶叶简史"
},
"passageNotes": [ { "label": "Paragraph A", "text": "…"}],
"questionExplanations": [ { "sectionTitle": "…", "mode": "group",
"questionRange": { "start": 1, "end": 8},
"text": "…", "items": [ …]}]
}
```

Key-set census over all 238 files: top-level keys are exactly
`{schemaVersion, examId, meta, passageNotes, questionExplanations}` in 231 files;
4 files add `sourceRefs`, 3 add `audit`. `meta` keys are always the 6 above.
`noteType` values: `总结` 170, `翻译` 24, `翻译+解析` 23, `详解` 10, `视觉详解` 5,
`题目解析` 4, `句段级翻译` 2.

### 2.2 `passageNotes` — Chinese passage translation/summary, per paragraph

- **Shape:** a **list** (not a map), each item exactly `{ "label": "...", "text": "..."}`
(1,612 items across all files, all with exactly these 2 keys).
- **Language:** `text` is **Chinese** (a full translation/paraphrase of the paragraph;
e.g. Paragraph A of the tea passage is rendered entirely in Chinese). `label` is
English: `Paragraph A`–`Paragraph H` (most common), or `Paragraph 1`…`Paragraph N`
for unlettered passages.
- **Coverage is incomplete:** 14 exams have an **empty** list
(`p1-high-240`, `p1-medium-246/247/249/251`, `p2-high-250`, `p2-low-240/242`,
`p2-medium-243/245/248`, `p3-medium-241/244/248`); otherwise 1–12 notes per exam
(mode 7–8; distribution: 0→14 exams, 4→11, 5→12, 6→45, 7→54, 8→57, 9→22, 10→11,
11→7, 12→1). There is **no per-question link** from a note — notes are passage-level only.

### 2.3 `questionExplanations` — NOT a per-question id→object map

- **Shape:** a **list of sections** (0–5 per exam: 0→21 exams, 2→63, 3→136, 4→17, 5→1).
Each section: `{ "sectionTitle": str, "mode": "group" | "per_question",
"questionRange": { "start": int, "end": int}, // present in 602/607 sections
"text": str, // present in 584/607 sections
"items": [ …]}`.
Section-key census: `{items, mode, questionRange, sectionTitle, text}` 579 sections;
same minus `text` 23; `{items, mode, sectionTitle, text}` (no range) 5.
- **Items:** each item has exactly `{ "questionNumber": int, "text": str, "questionId": str}`
— 2,841 items total, **zero** items missing `questionId` or `questionNumber`, zero
duplicate `questionId`s within an exam. `questionNumber` is the *display* number
(1-based within the passage); `questionId` is `q<n>` (internal id). Join to the exam
via `questionId`, or via `questionDisplayMap` for display numbers.
- **`mode` is unreliable as a content signal:** `group` 479 sections, `per_question` 128 —
but both modes contain the same `{questionNumber, text, questionId}` items, and `text`
at section level is often just the first item's text repeated (e.g. in `p1-high-01`
the group section's `text` duplicates item q1's text). Do not treat `mode` or
section `text` as structurally meaningful; **the items are the data**.
- **Item `text` format (Chinese, free text, one blob per question):** it concatenates,
with `\n` separators, some of: `（n）题目 n：…` (question stem restated),
`题目翻译：…` (Chinese translation of the question), `答案：…` (answer + Chinese gloss),
`解析：…` (reasoning, quoting the passage in English). There are **no separate fields**
for stem / translation / answer / reasoning — a native UI must either display the blob
or parse these Chinese prefixes heuristically. No `correctAnswer`, `keywords`,
`locator`, or per-question structured fields exist.
- **Coverage gaps:** 21 exams have **zero** sections (no per-question explanations at
all): `p1-high-231`, `p2-high-14`, `p2-low-08/103/148/222/51/62/65/75`,
`p3-low-078/100/54/56/74/76/83/85/88/97`, `p3-medium-169`. Across all exams,
**354 of 3,209 questions have no explanation item** (35 exams affected; the 21 empty
ones plus partial gaps such as `p1-high-118` q11–q13, `p2-high-09` q1–q8,
`p2-medium-10` q1–q7, `p3-low-078` q1–q26). No explanation item ever references a
`questionId` outside its exam's `questionOrder`.

### 2.4 Real example (verbatim, `p1-high-01`)

Section 1: `sectionTitle: "1. 段落标题匹配（Questions 1–8）"`, `mode: "group"`,
`questionRange: {start: 1, end: 8}`, items 8. Item q1:

```json
{
"questionNumber": 1,
"questionId": "q1",
"text": "（1）题目 1：为 Paragraph A 选择正确标题\n题目翻译：为 A 段选择正确的标题\n答案：viii（A chance discovery，一次偶然的发现）\n解析：定位 Paragraph A 中 “Dried leaves from a nearby bush fell into the boiling water... the Emperor... drank some, and found it very refreshing. And so, according to legend, tea was created”。该段核心内容是神农帝因干叶偶然落入沸水而发现茶的起源过程，与 “一次偶然的发现” 这一标题的含义完全相符，因此选择 viii。"
}
```

`passageNotes[0]` of the same exam: `{ "label": "Paragraph A", "text": "茶的起源可追溯至 5000 多年前的中国古代传说 —— 神农帝是一位技艺娴熟的统治者、富有创造力的科学家，同时也是艺术的赞助人。…传说中，茶就这样诞生了。"}`
(full Chinese translation of paragraph A).

### 2.5 How the reading page loads explanations (for the rebuild's data flow)

`unifiedReadingPage.js` loads `./<examId>.js`-style explanation scripts from
`assets/generated/reading-explanations/` via the `__READING_EXPLANATION_DATA__` registry
(`js/runtime/readingExplanationRegistry.js` in the same bundle). The explanation file is
optional — a missing file / empty sections render as "no explanation", never as an error.

---

## 3. Timer

There are **two different timers** — do not confuse them:

### 3.1 The countdown / stopwatch the user sees (`#timer`)

In `unifiedReadingPage.js`: `renderTimer`, `attachUnifiedTimer`, `setTimerRunning`,
`handleTimerExpired`, `handleCountdownExpired`; defaults in
`js/utils/practiceTimerPreferences.js` (`PracticeTimerPreferences.DEFAULTS`).

**Single passage (no suite):**
- Default mode is **`elapsed` — a count-up stopwatch, no limit.**
Defaults: `{ mode: 'elapsed', countdownMinutes: 60, limitEnabled: false,
limitMinutes: 60, expiryAction: 'warn'}`. Minutes are clamped to 1–240
(`clampMinutes`, `MAX_MINUTES = 240`, `MIN_MINUTES = 1`).
- User-configurable (persisted via `AppData.preferences.getTimer/setTimer`, scope
`reading`): mode `elapsed` | `countdown`; `countdownMinutes` (default 60);
separate `limitEnabled` + `limitMinutes` (default 60) that caps even elapsed mode;
`expiryAction`: `warn` (default) | `auto-submit` | `lock`.
- The passage header text "You should spend about 20 minutes on Questions 1–13" is
**static passage HTML, not a timer** — there is no 20-minute timer anywhere.
- Display: `MM:SS` (`formatTimerSeconds`) in elapsed/countdown modes; in suite-countdown
mode it shows `"<n> minutes remaining"`. Warn styling only: `COUNTDOWN_WARN_10_MIN = 600`
(10 min) and `COUNTDOWN_WARN_5_MIN = 300` (5 min) add CSS classes. Tick interval 250 ms.
- **Pause: yes — tap the timer.** `attachUnifiedTimer` toggles `setTimerRunning` on
`#timer` click. Pausing records `pagePausedAtMs`; resuming adds the paused span to
`pagePausedOffsetMs`, so elapsed time excludes pauses. `renderTimer` dims the timer
(opacity 0.5) and adds class `paused` while paused. `syncPagePauseState` is the
mechanism; the countdown also freezes (elapsed is computed from anchor minus paused
offset).
- **At zero, single passage:** `handleTimerExpired(preferences)` — guarded by
`state.timerExpiryHandled` (fires once) and skipped if already submitted / read-only /
review / memorize mode. `warn` → nothing happens except the `timer-expired` class
(the user can keep answering indefinitely). `auto-submit` → `handleSubmit()` on a
0 ms timeout. `lock` → `setTimerLockMode(true)`: disables all inputs, reset button,
notes controls and drag interactions (`timer-locked-mode`).

**Suite mode (see §4):** the reading page is *forced* into countdown — `suiteTimerMode`
is always `'countdown'` and `suiteTimerLimitSeconds` is always `3600` at session creation.
`renderTimer` computes `displaySeconds = limitSeconds − elapsed` from the **shared**
suite anchor (below). At zero in suite mode the preference `expiryAction` is **ignored**:
`renderTimer` calls `handleCountdownExpired()` (once, via `state.countdownExpiredAutoSubmit`),
which stops the timer and calls `handleSubmit()` for the *current* passage; the suite
mixin then advances/finalises. Fallback if no limit was passed: 60 minutes
(`minutesToSeconds(60, 60)`).

### 3.2 Per-question foreground-time attribution (`ReadingTiming`, separate system)

`js/services/readingTiming.js` (`ReadingTiming.Meter`) + `readingTimingController.js`:
measures **how long each question/group was the foreground selection** — for the review
screen's "time per question" table, not for any limit. Rules: only counts while the page
is visible, focused, the timer is running and not in review; ticks every 5 s;
a gap > 5 s between ticks is discarded (`unobserved-gap`); background / blurred / paused /
review time is excluded; multi-question groups are timed as one unit (never split);
`unallocatedMs` holds foreground time with no question selected. Saved every 5 s and on
state changes; restoring may lose the unsaved tail. This is analytics, not a countdown,
and it never submits anything.

### 3.3 Timer numbers (summary)

| Setting | Value |
|---|---|
| Single passage, default | count-up (`elapsed`), no limit |
| Single passage, countdown option | user-set minutes, default **60**, clamp 1–240 |
| Single passage, optional limit | `limitEnabled` default false; `limitMinutes` default **60** |
| Suite (all modes) | **countdown, 60 min = 3,600 s, shared across P1+P2+P3** |
| Warn thresholds | 10 min (600 s), 5 min (300 s) — CSS only |
| Tick | 250 ms display; 5 s attribution meter |
| Pause | tap `#timer`; elapsed excludes paused spans |
| Expiry, single | `warn` (default, keep going) / `auto-submit` / `lock` (disable inputs) |
| Expiry, suite | always auto-submits the current passage |

---

## 4. Suite mode (套题)

Implementation: `js/app/suitePracticeMixin.js` in `session.bundle.js` (the mixin is also
loaded by the browse/library shell, not by the reading page alone). The reading page
participates via query params / `postMessage` init data (§4.3).

### 4.1 Flow modes and selection

- `resolveSuitePreferenceForMixin`: `flowMode` ∈ `classic` (经典模式, default) |
`simulation` (模拟模式) | `stationary` (驻足模式); `frequencyScope` ∈ `high` (仅高频) |
`high_medium` (高频+次高频) | `all` (default) | `custom` (自选套题).
`autoAdvanceAfterSubmit = (flowMode!== 'stationary')`.
- **Random draw** (`startSuitePractice`): pool = the active library index
(`_fetchSuiteExamIndex` → `LibraryManager` / `resolveActiveLibraryIndex`), filtered to
`type === 'reading'` and by frequency scope (`_isSuiteFrequencyIncluded`: `high` accepts
`high/高频/ultra-high/超高频/high frequency`; `high_medium` adds
`medium/mid/高频/次高频/中频/ultra-high/very-high/…`; `all`/`custom` accept everything).
Then, for each category in order `['P1', 'P2', 'P3']`, pick **one exam uniformly at
random** (`Math.floor(Math.random() * pool.length)`) from that category's pool.
Pool sizes in this release (manifest): P1 74, P2 78, P3 87.
Manifest frequency labels are inconsistent (`高频` 88, `中频` 82, `low` 43, `低频` 22,
`次高频` 4) — note `low`/`低频` are English/Chinese variants of the same bucket.
- **De-duplication vs. history:** exams already practised (any record, including inside
past `suiteEntries`) are excluded first (`_collectPracticedReadingExamIds`); if a
category's unpractised pool is empty, it falls back to the full pool with a warning
("已全部练习过，已自动放宽为允许重复抽题"). If a category pool is empty at all, the
suite refuses to start. Only **one** suite session may be active at a time; an
unfinished suite must be Continued or Abandoned first.
- **Custom (自选) mode:** `frequencyScope === 'custom'` opens a 3-stage picker
(`_startCustomSuiteSelection`): the user hand-picks one exam per category in P1→P2→P3
order (`pickedOrder`), then `confirmCustomSuiteSelection` builds the sequence from the
draft in picked order. Same 3-exam shape, user-chosen instead of random.

### 4.2 Session / sessionId mechanism

- `_generateSuiteSessionId()`: `'suite_' + Date.now().toString(36) + '_' +
Math.random().toString(16).slice(2, 8)` — e.g. `suite_<base36time>_<6 hex>`. This is the
**`suiteSessionId`** passed everywhere.
- `_launchSuiteSessionFromSequence(sequence, …)` builds the session object:

```js
{ id: suiteSessionId, status: 'active', startTime: timerAnchorMs,
sequence: [{ examId, exam} × 3], currentIndex: 0, results: [],
draftsByExam: {}, elapsedByExam: {},
globalTimerAnchorMs: timerAnchorMs, suiteTimerAnchorMs: timerAnchorMs,
suiteTimerMode: 'countdown', suiteTimerLimitSeconds: 3600,
suiteTimerPausedOffsetMs: 0, suiteTimerPausedAtMs: null, suiteTimerRunning: true,
flowMode, frequencyScope, autoAdvanceAfterSubmit, activeExamId: <first examId>,
windowRef, windowName: 'ielts-suite-mode-tab'}
```

`timerAnchorMs = Date.now()` at launch — one anchor for the whole suite.
- **Transport to the reading page** (two equivalent channels, both read by the page):
- *Classic/stationary (separate window/tab):* `openExam(examId, { suiteSessionId,
suiteFlowMode, suiteTimerMode, suiteTimerLimitSeconds, sequenceIndex, sequenceTotal,
target: 'tab', windowName: 'ielts-suite-mode-tab'})`. The page reads them from the
URL query string (`applyQueryParams`-equivalent code in `unifiedReadingPage.js`:
`suiteSessionId`, `suiteTimerAnchorMs`/`globalTimerAnchorMs`, `suiteTimerMode`,
`suiteTimerLimitSeconds`, `suiteFlowMode`, `suiteSequenceIndex`, `suiteSequenceTotal`)
and from `postMessage` init data (same field names, plus `suiteTimerPausedOffsetMs`,
`suiteTimerPausedAtMs`, `suiteTimerRunning`). `suiteFlowMode === 'simulation'` also
sets `state.simulationMode` + `simulationCtx { currentIndex, total (default 3),
isLast, canPrev, canNext}`.
- *Simulation (inline, single page):* `initializeInlineSimulationSuite` sets
`state.suite.inline = true` with `state.suite.sequence` and per-exam slots
(`slotsByExamId`); the one page hosts all three passages and navigates between them
in-page (`_sendSimulationContext`, `_simulationNavigate…`). Submit builds one combined
submission (`buildInlineSuiteSubmissionSnapshot`, `suiteSubmission: true`) that the
mixin handles via `_handleInlineSimulationSuiteSubmit`.
- **Per-passage hand-off:** each passage page, on submit, posts its result
(`handleSuitePracticeComplete(examId, data)` in the mixin): it checks
`data.suiteSessionId === session.id`, rejects submits for a non-active exam
(`inactive_suite_exam`), normalises the result (`_normalizeSuiteResult`: takes the
passage's own `scoreInfo`/`answers`/`answerComparison` verbatim — **the suite does no
re-scoring**), stores it in `session.results`, syncs timer state from the payload
(`_syncSuiteTimerFromPayload`: anchor, paused offset, running/pausedAt — paused offset
is `max(existing, incoming)`, never decreased), then either auto-advances
(`_advanceSuiteToNext`, opening the next exam in the same window) or, on the last
passage, finalises. In `stationary` mode there is no auto-advance; the user navigates
manually and the suite finalises only once all three results exist.
- **Recovery:** the session is persisted after every step (`_commitSuiteRecovery`,
`AppData.recovery` + `windowSession 'simulation'` snapshot). A crashed/closed suite can
be resumed (`resumeSuitePractice`); recovery validation requires the exact 3-exam
sequence, one result per exam, and consistent scores. Finalisation is gated by an
operation id `practice-suite:<suiteSessionId>:finalize` and a single-flight promise
(`_finalizeSuiteRecordWithGate`); an incomplete finalise bounces the session back to
`active` at the first missing passage instead of saving a partial record.

### 4.3 Shared timer — yes, one 60-minute clock for the whole suite

- One anchor (`suiteTimerAnchorMs`/`globalTimerAnchorMs`, set once at launch) and one
limit (**3,600 s**) are shared by all three passages; each passage page computes
`elapsed = now − anchor − pausedOffset` and `remaining = 3600 − elapsed`. There is **no
per-passage timer** in suite mode and no per-passage reset — P2 starts with whatever
time P1 consumed.
- Pause is global: pausing in any passage page pauses the shared clock (offset synced
back to the session on submit/navigation: `_syncSuiteTimerFromPayload`,
`_computeSuiteElapsedSeconds`).
- Per-passage elapsed is *derived*, not measured independently:
`_deriveSuiteExamElapsedSeconds(session, examId, totalElapsed) = totalElapsed −
Σ elapsedByExam[other exams]`, clamped to never decrease below a previously stored
value. So the three per-passage durations always sum to the suite total (up to
rounding/clamping).
- At zero (§3.1): the current passage auto-submits; the mixin advances or finalises as
usual. The other passages are **not** auto-submitted — they are submitted when the
user reaches them (or the suite is finalised incomplete, which is refused: see §4.4).

### 4.4 Combined score — plain sums, no weighting, no band

`finalizeSuiteRecord` (only when all 3 results are present and valid):

```js
totalCorrect = Σ results[i].scoreInfo.correct
totalQuestions = Σ results[i].scoreInfo.total
accuracy = totalCorrect / totalQuestions
percentage = Math.round(accuracy * 100)
totalDuration = round((completionTime − timerAnchorMs − pausedOffsetMs) / 1000)
```

- The saved record: `{ id: session.id, examId: 'suite-' + session.id,
title: '<date>套题练习<n>', type: 'reading', suiteMode: true, frequency: 'suite',
duration: totalDuration, totalQuestions, correctAnswers: totalCorrect, accuracy,
percentage, scoreInfo: { correct, total, accuracy, percentage},
answers: { '<examId>::<qid>': answer, …}, // prefixed keys!
answerComparison: { '<examId>::<qid>': comparison, …},
suiteEntries: [ { examId, title, category, sessionId, browseScore, duration,
scoreInfo, answers, answerComparison, …} × 3], …}`.
Note the `examId::qid` prefixing in the aggregated maps — a rebuild must reproduce it
if it wants record compatibility; per-passage `questionId`s collide otherwise
(each passage has its own q1…q13).
- Each passage's `scoreInfo` is trusted as submitted (its `source` is
`'unified_reading_page'`); the suite only re-derives `accuracy`/`percentage` if the
submitted ones are missing/non-finite. Validation (`_isValidSuiteScoreInfo`) requires
`0 ≤ correct ≤ total`, `0 ≤ accuracy ≤ 1`, `0 ≤ percentage ≤ 100`.
- The same sum logic exists for the legacy multi-suite path (`aggregateScores` in the
mixin, `source: 'multi_suite_aggregated'`): sums `correct`/`total` across results.
- **No band score, no per-passage weighting, no difficulty adjustment.** A 13-question
P1 and a 26-question P3 contribute by raw question count (via `total`, which itself
includes multi-choice weights — §1.3).

### 4.5 Suite record identity

- Practice-record id = the suite session id; `examId = 'suite-' + session.id`;
`metadata.suiteSessionId`, `suiteEntryCount: 3`, `suiteSequence` (a per-day sequence
number, `_resolveSuiteSequenceNumber(startTime)`), title `<date>套题练习<n>`.
Individual passage records are **not** also saved as standalone practice records in
suite mode — only the one aggregated suite record (plus the per-passage entries
inside `suiteEntries`).

---

## 5. Word-limit hints

### 5.1 Where they live

**Only in the instruction text inside `questionGroups[].bodyHtml`** (and, for a few
groups, `leadHtml`). There is no `wordLimit` / `maxWords` field in any exam file, no
limit in `questionGroups` objects (keys are only `groupId, kind, questionIds, bodyHtml,
leadHtml?, allowOptionReuse?, sourceTaskId?`), and no limit in `answerKey` or `meta`.

Exact phrasing variants found (counts = groups, of 660):

| Phrase (verbatim, as it appears in bodyHtml) | Groups |
|---|---|
| `Choose ONE WORD ONLY from the passage for each answer` | 97 (+4 `ONE WORD ONLY from the passage for each answer` without "Choose") |
| `Choose NO MORE THAN TWO WORDS from the passage for each answer` | 32 (+2 `… from the text …`) |
| `Choose NO MORE THAN THREE WORDS from the passage for each answer` | 12 |
| `Choose ONE WORD AND/OR A NUMBER from the passage for each answer` | 8 (+3 `… from the text for each`, +1 without "Choose") |
| `Choose NO MORE THAN TWO WORDS AND/OR A NUMBER from the passage for each answer` | 7 (+1 with `AND / OR` spaced, +1 `… from the text …`) |
| `Choose NO MORE THAN THREE WORDS AND/OR A NUMBER from the passage for each answer` | 4 |
| `ONE WORD AND/OR A NUMBER from the text for each` (truncated variant) | 3 |

Phrasing notes: "from the passage" vs "from the text" varies by source file; "AND/OR"
is sometimes spaced `AND / OR`; the instruction always ends with `for each answer`
(or `for each` in the truncated variant). Groups **without** any word-limit phrase:
58 `table_completion` groups, 23 `short_answer`, 22 `summary_completion`, 6
`sentence_completion` — these either have no instruction at all in `bodyHtml` or a
different instruction (e.g. table groups often just present the table).

### 5.2 Enforcement at answer-check time: none

Searched `reading-page.bundle.js`, `session.bundle.js`, `practice.bundle.js` for
`wordLimit`, `maxWords`, `enforceWord`, `word limit`, `NO MORE THAN`: **zero hits in
JavaScript**. The scoring path (§1.1) never counts words. Consequences:

- Typing four words where the instruction says "NO MORE THAN THREE WORDS" is scored
purely by string comparison against the key — if the four words happen to equal the
key (impossible if the key itself is ≤3 words, since comparison is whole-string),
it would still pass; otherwise it fails for *not matching*, not for exceeding the limit.
- There is no warning, no truncation, no per-word validation in the input, and no
`maxlength` word-count logic in the scoring code. A rebuild that wants real IELTS
behaviour must add word counting itself (count space-separated tokens; hyphenated
words count as one word per IELTS convention — but note the upstream has no such rule,
so this is a new decision, not a port).
- The only thing that *approximates* a limit is the answer key itself: keys are short
(1–3 words, occasionally `non-timber forest products` = 4 words), so an over-long
answer can never equal a key. But an over-long answer that is a *prefix* of nothing
fails silently with no "too many words" feedback — the review screen just shows it
as wrong.

---

## 6. Things the rebuild must decide (upstream gives no answer)

1. **Band score:** upstream computes none. If the native app shows a band, the conversion
table (raw /40 → band 0–9) must be sourced from IELTS conventions, not from this code.
2. **Sentence-endings type:** no kind/type exists; classify by instruction-text regex
(`sentence ending(s)|correct ending`) if the UI needs the label.
3. **Note-completion label:** upstream labels it `other`; the rebuild should label it
explicitly from `kind === 'notes_completion'`.
4. **`'4/four'` key (`p1-low-34` q11):** unanswerable upstream; fix the data to
`['4', 'four']`.
5. **Explanation gaps:** 1 exam with no file (`p3-low-240`), 21 exams with no per-question
explanations, 354 questions without an item, 14 exams with no passage notes — the UI
must handle "no explanation available" as a normal state.
6. **Word limits:** not enforced upstream; decide whether to enforce (and how to count
hyphenated words / numbers) as a product decision.
7. **Type labels for stats:** do not reuse upstream `questionTypePerformance` keys
verbatim — they mislabel `matching` (all → `matching-features`), `multi_choice`
(→ `other`), `notes_completion` (→ `other`), `diagram_completion` (mostly
→ `flow-chart`). Derive labels from kind + instruction text + input primitive.
8. **Suite timer on expiry:** upstream auto-submits only the *current* passage at zero;
a rebuild that wants a hard 60-minute cutoff for the whole suite must add that itself.
