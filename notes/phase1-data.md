# Phase 1 — Data archaeology: upstream exam data (IELTS-practice v0.6.3.2)

Source: official release v0.6.3.2 of `sallowayma-git/IELTS-practice`, unpacked read-only at
`/tmp/ielts-zip` (28 MB). Scope of this phase: exam data + question structures only.
Explanations (`assets/generated/reading-explanations/`, one file per exam) and listening data were
**not** analysed — Phase 2 scope.

Method: every file was parsed as JSON (manifest + all 239 exam files, 0 parse failures) and
scanned with Python; no counts below are estimated from samples. All counts verified 2026-11-29.

**Headline numbers:** 239 exams · 660 question groups · 3,209 questions · 15 IELTS question
types present · 14 distinct `kind` values (see §3 — `kind` is a *widget* label, **not** the
IELTS type; the true type must be derived per group from instruction text + widget + answer shape).

---

## 1. Manifest — `assets/generated/reading-exams/manifest.js` (221,946 bytes)

### 1.1 Wrapper shape

```js
(function registerReadingExamManifest(global) {
'use strict';
const PATH_ROOT = { "reading": "三月/", "listening": "ListeningPractice/"};
const manifest = { "p1-high-01": {...},...}; // 239 entries, keyed by examId
//... helper fns: resolveReadingExamId, cloneQuestionTypeMetadata, buildReadingExamIndex...
global.__READING_EXAM_MANIFEST__ = manifest;
global.__READING_EXAM_ALIASES__ = Object.freeze(Object.assign({}, RETIRED_EXAM_IDS));
global.resolveReadingExamId = resolveReadingExamId;
global.__READING_EXAM_INDEX__ = buildReadingExamIndex();
global.__READING_EXAM_INDEX__.pathRoot = clonePathRoot();
global.__READING_EXAM_PATH_ROOT__ = clonePathRoot();
global.getReadingExamIndex = getReadingExamIndex;
global.completeExamIndex = getReadingExamIndex();
})(typeof window!== "undefined"? window: globalThis);
```

The manifest object itself is plain JSON (extractable by brace-matching from `const manifest = {`).
`buildReadingExamIndex()` projects each entry to
`{id, title, category, frequency, questionTypes, questionTypeDetails, difficultyScore, path,
filename, hasHtml, hasPdf, pdfFilename, sourceKind, type: 'reading'}` plus `index.pathRoot`.

Also present: `RETIRED_EXAM_IDS` — 3 retired → current aliases (converter must resolve these):
`p2-high-192 → p2-low-104`, `p2-low-051 → p2-low-140`, `p2-medium-058 → p2-low-147`.

### 1.2 Fields per exam entry

| Field | Presence | Notes |
|---|---|---|
| `examId` | 239/239 | == key == filename stem == `dataKey` |
| `dataKey` | 239/239 | always == `examId` |
| `script` | 239/239 | `"./<examId>.js"` |
| `title` | 239/239 | English + Chinese, e.g. `"A Brief History of Tea 茶叶简史"`; all 239 distinct |
| `category` | 239/239 | `P1` 74 · `P2` 78 · `P3` 87 |
| `frequency` | 239/239 | **5 raw values, inconsistent**: `高频` 88 · `中频` 82 · `low` 43 · `低频` 22 · `次高频` 4. Note `low` (English) vs `低频` are different strings for the same tier. Exam-file `meta.frequency` normalises to `high` 87 / `medium` 88 / `low` 64 (see §2.2) — the two disagree by 1 exam on high/medium, so do not assume a mapping; use `meta.frequency` as canonical. |
| `difficultyScore` | 239/239 (key present) | **number in 186, `null` in 53**. Values: 1 (×1), 1.5 (×1), 2 (×9), 2.5 (×34), 3 (×27), 3.5 (×45), 4 (×37), 4.5 (×23), 5 (×9). No score > 5. |
| `frequencyMonth` | 178/239 | `2026-10` (129) · `2026-11` (49); absent in 61 |
| `path` | 239/239 | Legacy Windows-style source path, e.g. `睡着过项目组/2. 所有文章(11.20)[192篇]/1. P1 - A Brief History of Tea 茶叶简史/` — not needed by the app, keep only for provenance |
| `filename` | 239/239 | Legacy source `.html` filename |
| `hasHtml` | 239/239 | always `true` |
| `hasPdf` | 239/239 | `true` 220 · `false` 19. **Quirk:** 11 of the 19 `hasPdf:false` entries still carry a non-empty `pdfFilename`; 8 have `pdfFilename: ""`. No PDFs are bundled in the zip, so `hasPdf`/`pdfFilename` are metadata only — the app cannot open PDFs from this data. |
| `pdfFilename` | 231/239 non-empty | e.g. `ReadingPractice/PDF/1. P1 - A Brief History of Tea 茶叶简史.pdf` |
| `sourceKind` | 239/239 | always `"generated-reading"` |
| `zyzPassageId` | 174/239 | e.g. `passage.b011.new-005.a-brief-history-of-tea`; absent in 65 |
| `questionTypes` | 239/239 | 1–4 types per exam: 1 type ×2 exams, 2 ×75, 3 ×156, 4 ×6. **This is a per-exam set, in no reliable order — it does NOT align with group order** (§3.1). |
| `questionTypeDetails` | 239/239 | `{<type>: [<variant>,...]}` — variant vocabulary below |

### 1.3 The 15 question types in the manifest (exam counts)

| # | Type | Exams | `questionTypeDetails` variants (count of exams listing it) |
|---|---|---|---|
| 1 | `multiple-choice` | 105 | `single_choice` 75 · `choice_set` 31 (sums to 106 — one exam lists both) |
| 2 | `summary-completion` | 105 | `option_mapping` 33 · `text_entry` 72 |
| 3 | `true-false-not-given` | 84 | `single_choice` 84 |
| 4 | `matching-features` | 66 | `option_mapping` 66 |
| 5 | `yes-no-not-given` | 52 | `single_choice` 52 |
| 6 | `matching-information` | 52 | `option_mapping` 52 |
| 7 | `note-completion` | 42 | `text_entry` 42 |
| 8 | `heading-matching` | 35 | `option_mapping` 35 |
| 9 | `sentence-completion` | 32 | `text_entry` 32 |
| 10 | `table-completion` | 26 | `single_choice` 17 · `text_entry` 10 (sums to 27 — one exam lists both) |
| 11 | `short-answer` | 17 | `text_entry` 16 · `option_mapping` 1 |
| 12 | `matching-sentence-endings` | 11 | `option_mapping` 11 |
| 13 | `flow-chart` | 8 | `text_entry` 8 |
| 14 | `diagram-labelling` | 6 | `text_entry` 6 |
| 15 | `classification` | 3 | `option_mapping` 3 |

Variant semantics (confirmed against the HTML): `single_choice` = one radio answer per question;
`choice_set` = pick-2/3 checkboxes sharing one option list; `option_mapping` = drag/select a letter
(or roman numeral) from a pool; `text_entry` = free-text input. **Do not trust
`questionTypeDetails` per group either** — e.g. `short-answer` lists `option_mapping` once, and
`table-completion` lists `single_choice` 17 times although most `table_completion`-kind groups are
really matching-information radio grids (§3).

---

## 2. Exam files — `assets/generated/reading-exams/<examId>.js` (239 files)

### 2.1 Wrapper

```js
(function registerReadingExamData(global) {
'use strict';
if (!global.__READING_EXAM_DATA__ || typeof global.__READING_EXAM_DATA__.register!== "function") {
throw new Error("reading_exam_registry_missing");
}
global.__READING_EXAM_DATA__.register("<examId>", {...JSON...});
})(typeof window!== "undefined"? window: globalThis);
```

Extraction rule for the converter: strip up to `.register("<examId>", ` and the trailing `);`
— the payload between is strict JSON (all 239 parse with `json.loads`). `examId` in the payload
always equals the filename stem and the register argument.

### 2.2 Top-level JSON keys

`schemaVersion`, `examId`, `meta`, `passage`, `questionGroups`, `answerKey`,
`questionOrder`, `questionDisplayMap` — present in **239/239**.
`sourceRefs`, `audit` — present in **221/239**, absent in the same 18 exams (see §2.6).

| Key | Shape |
|---|---|
| `schemaVersion` | Always the string `"ReadingExamSourceV1"` (239/239) |
| `examId` | String, == filename stem |
| `meta` | Object, §2.3 |
| `passage` | `{blocks: [<exactly 1 block>]}` in 239/239 |
| `questionGroups` | Array, 1–5 groups/exam: 1 ×6, 2 ×66, 3 ×147, 4 ×19, 5 ×1. **660 groups total** |
| `answerKey` | `{qN: <string \| string[]>}` — one entry per question, keys exactly == union of all `questionIds` (0 mismatches in 239 exams), no duplicates |
| `questionOrder` | `["q1", "q2", …]` — **always exactly the concatenation of the groups' `questionIds` in group order** (0 exceptions). Length = #questions: 13 ×150, 14 ×83, 16 ×3, 11 ×1, 12 ×1, 26 ×1 |
| `questionDisplayMap` | `{qN: "<display number>"}` — §2.7 |

### 2.3 `meta`

Key sets vary (6 shapes): always `category, frequency, title`; plus `frequencyMonth`
(178), `legacyFilename` + `legacyPath` + `pdfFilename` (214), `questionIntroHtml` (221),
`sourceDoc` (only 3 exams: `P2 - How do plants talk to each other(2).docx`,
`P2 - War of the Plants(1).docx`, `P3 - The Causes of Linguistic Change(1).docx`).

- `category`: `P1`/`P2`/`P3` (matches manifest).
- `frequency`: normalised `high` 87 / `medium` 88 / `low` 64 (cf. manifest's 5 raw values).
- `title`: same bilingual title as manifest.
- `questionIntroHtml`: `"<h3>Questions</h3>"` ×174 · `""` ×15 · ranged e.g.
`"<h3>Questions 1–6</h3>"` ×5, `"<h3>Questions 1–5</h3>"` ×5, `"<h3>Questions 1–13</h3>"` ×3,
`"<h3>Questions 14–26</h3>"` ×3, `"<h3>Questions 27–40</h3>"` ×2, others ×1 each · absent ×18.
This is a heading only — the real per-group headings live in each group's `bodyHtml`
(`<h4>Questions X–Y</h4>`). The converter can ignore `meta.questionIntroHtml`.
- `legacyFilename` / `legacyPath` / `pdfFilename`: provenance strings; 25 exams have them as
`null`, 6 as `""`, rest populated. Not needed by the app.

### 2.4 `passage.blocks` — see §4 (passage spec). One block, `blockId: "passage-main"` always.

### 2.5 `questionGroups[]` — see §3 (kind catalog). Fields:

| Field | Presence (of 660 groups) | Notes |
|---|---|---|
| `groupId` | 660 | Always `"group-1"` … `"group-5"` (sequential per exam) |
| `kind` | 660 | 14 values, §3 |
| `questionIds` | 660 | `["q1", …]`; sizes 1–14 (5 ×163 groups, 4 ×153, 6 ×110, 3 ×74, 7 ×73, 2 ×47, 8 ×22, 1 ×9, 14 ×5, 9 ×3, 13 ×1). **Total 3,209 questions** |
| `bodyHtml` | 660 | The question UI as HTML. **Empty string in 5 groups** — but those 5 hide their full content in `leadHtml` instead (§3.5); there is no group with neither. Median length 2,374 chars, max 9,732 |
| `leadHtml` | 190 | Usually just `"<h3>Questions</h3>"` (165) or a ranged variant (`"<h3>Questions 1–6</h3>"` etc., 20). **In 5 exams it holds the entire question HTML** (§3.5). Otherwise ignore it — `bodyHtml` is the content |
| `allowOptionReuse` | 113 | `true` ×40 · `false` ×73. Only on `matching` (110 groups), `short_answer` (2, both in `p2-medium-217`), `classification` (1). Hint only: verify against an "NB You may use any option/letter more than once" note in the text; do not treat as authoritative |
| `sourceTaskId` | 11 | Only 3 exams' groups, e.g. `task.b009.p1-070.notes.q01-07`, `task.b007.p2-060.choice-set.q20-21`. Internal provenance; ignore |

**One short real example** (a whole group entry, `p1-high-230`, kind `notes_completion`):

```json
{
"groupId": "group-1",
"kind": "notes_completion",
"questionIds": ["q1", "q2", "q3", "q4", "q5", "q6"],
"leadHtml": "<h3>Questions</h3>",
"bodyHtml": "<div class=\"group\" id=\"q1-2-3-4-5-6-anchor\"><h4>Questions 1-6</h4><p>Complete the notes below.</p><p>Choose <strong>ONE WORD ONLY</strong> from the passage for each answer.</p>…<div class=\"notes-completion\"><h5>The early history of graphite in Britain</h5><ul><li>Graphite was first found below a <strong>1</strong> <input class=\"blank\" name=\"q1\" type=\"text\"> blown down in a storm.</li>…"
}
```

### 2.6 `sourceRefs` / `audit` (221 exams; absent in the same 18)

`sourceRefs` shapes: `{shuiHtml, pdf, ieltsHtml}` ×205 · `{pdf}` only ×10 ·
`{decodedPayloadSha256, html, month, package, passageId, sourceFiles}` ×4 (newer pipeline) ·
`{ieltsHtml, pdf, previousShuiHtml, previousShuiPdf, sourcePdf}` ×1 · `{docx}` ×1.
Values are legacy file paths (e.g. `IELTS/P1/A Brief History of Tea.html`). Provenance only.

`audit`: `{matchStatus, matchConfidence, verifiedAt, notes}` ×217 · `{matchStatus, notes}` ×4.
`matchStatus`: `matched` 131 · `shui_only` 67 · `word_docx_visual_answer_verified` 6 ·
`imported` 4 · `pdf_visual_answer_verified` 4 · `manual` 3 ·
`imported_docx_visual_answer_verified` 3 · `extracted` 2 · `pdf_text_rebuilt` 1.
`matchConfidence`: `1` ×131 · `0` ×67 (= the `shui_only` set) · `0.93–0.98` ×19.
`notes` is usually a widget signature, e.g. `signature:radio,text,textarea,dragdrop,table` (×96)
— note `textarea` never actually occurs in any `bodyHtml` or passage (0 hits), so the signature
is a coarse source-side fingerprint, not a reliable widget inventory. `verifiedAt` is an ISO
timestamp (e.g. `2026-03-11T14:43:21.982Z`). **Converter: keep `audit.matchStatus`/
`matchConfidence` as a data-quality flag if wanted; nothing else here is needed.**

### 2.7 `questionOrder` / `questionDisplayMap`

- `questionOrder`: `["q1"…"qN"]`, always the groups' `questionIds` concatenated in order.
The converter can regenerate it; it carries no extra information.
- `questionDisplayMap`: `{qN: "<number or range>"}` — maps internal ids to the **printed
IELTS question numbers** shown to the user. This is the only place the display numbers live
in structured form (they also appear as text inside `bodyHtml` headings).
- P1 exams: `1`–`13` (all 74 normal).
- P2 exams: normally `14`–`26`, but the value set across P2 runs `14`–`32` because
`p2-low-96` starts at `17` and ends at `32`, and `p2-low-08`/`p2-low-87` (16 questions)
run `14`–`29`.
- P3 exams: normally `27`–`40`, **except** `p3-low-078` (26 questions, display `1`–`26` —
a standalone passage numbered as if it were P1) and `p3-low-219`, whose `q12` maps to
the **range string `"38-40"`** (one internal question covering printed Q38–40; its
`answerKey` is the 3-letter list `["A","D","E"]`).
- **Converter need: YES — keep `questionDisplayMap`.** Display numbers are what the user
sees, what `<h4>Questions X–Y</h4>` headings say, and what text-input `id`s use
(`id="q37_input"` is the *display* number while `name="q11"` is the internal id).
Do not assume `display = index + offset`; read the map (and handle the one range value).

### 2.8 `answerKey` — value shapes and normalisation the converter must do

- 3,178 string answers + **31 list answers**. A list means "any of these is accepted"
(accepted alternatives, e.g. `["hammer", "hammer bone"]`, `["60,000", "60000", "60 000"]`).
**Single-element lists also occur** (e.g. `["turbulent"]`, `["fibre"]`) — treat a 1-list
exactly like a string. Exception: the two multi-select groups whose answer is a list of
*letters* (`p1-medium-57 q11: ["C","E","G"]`, `p3-low-219 q12: ["A","D","E"]`) — there the
list is the *set* of correct choices for one internal question, not alternatives.
Distinguish by kind: `multi_choice` + list-of-letters = choice set; anything else + list
= alternatives.
- **Case is not normalised upstream.** Letter answers appear lowercase in 7 groups
(`p3-high-204`, `p3-high-206`, `p3-high-212` ×2, `p3-low-078`, `p3-low-198`, `p3-medium-197`:
`'d'`, `'b'`, `'g'` … — including `'g'` for a matching-information group). TFNG/YNNG
answers appear as `TRUE/FALSE/NOT GIVEN`, `YES/NO/NOT GIVEN`, **and** lowercase
(`true`/`false`/`not given` ×29/29/52 radio values; `yes`/`no` ×23/23) and mixed case
(`True`/`False`/`Not Given` ×4 each). **Converter must uppercase + trim before comparing.**
- `yes_no_not_given` groups' answers are `YES`/`NO`/`NOT GIVEN` — **except `p1-high-227`**,
whose kind is `yes_no_not_given` and whose manifest type is `true-false-not-given`, but
whose body HTML says `TRUE`/`FALSE`/`NOT GIVEN` in both instruction and radio values and
whose answers are `TRUE`/`FALSE`/`NOT GIVEN`. The body HTML wins: that group is TFNG.
(Its manifest entry is wrong; see §3.4.)
- Free-text answers are passage words/phrases as-is (case varies: `'1906'`, `'Australia'`,
`'the sahara desert'`, `'29 centimetres'`). Scoring should compare case-insensitively
and probably whitespace/punctuation-insensitively — upstream gives no normalisation rule.
- Embedded duplicates: 47 `<input>` tags in 8 exams carry a `data-answer="…"` attribute
(e.g. `<input name="q7" class="blank" data-answer="waterproof cloth">`); all 47 agree
with `answerKey`. `answerKey` is authoritative; `data-answer` can be ignored (or used as
a cross-check).


---

## 3. Question-group `kind` catalog — all 660 groups

### 3.0 The one rule that matters

**`kind` is the source UI widget, not the IELTS question type.** The manifest's
`questionTypes` is a per-exam *set* (no order). Neither can be used alone to type a group:
in the 213 exams where `#groups == #manifest-types`, zipping them in order disagrees
constantly (e.g. `table_completion` kind ↔ `matching-information` 32× vs `table-completion`
22×; `sentence_completion` kind ↔ `note-completion` 30× vs `sentence-completion` 27×).

The reliable classifier is, per group (using `leadHtml + bodyHtml` text + widget + answer
shape): instruction phrase → type; widget/answer shape disambiguates the rest. The
deterministic rule set used for the counts in §3.2 is in §3.3. It classifies **660/660**
groups (30 needed variant-phrase rules — listed in §3.4 as edge cases, all resolved).

### 3.1 Kind counts (raw `kind` field)

| `kind` | Groups | Typical widget (HTML markers) |
|---|---|---|
| `matching` | 113 | Drag-drop pool + `match-dropzone`s; `headings-pool` / `options-pool` + `drag-item`s |
| `summary_completion` | 92 | Text `<input>` blanks in a summary paragraph; or drag-drop word bank (`drop-target-summary` + `draggable-word`) |
| `single_choice` | 85 | Radio A–D per question (`radio-options`, `question-item`) |
| `true_false_not_given` | 83 | Radio TRUE/FALSE/NOT GIVEN per statement (`radio-options`) |
| `table_completion` | 68 | **Mostly a `<table class="matching-table">` radio grid** (matching-information), not a completion table |
| `sentence_completion` | 67 | Text blanks inside notes/sentences (`notes-completion` `<ul>`) |
| `yes_no_not_given` | 50 | Radio YES/NO/NOT GIVEN per statement |
| `multi_choice` | 46 | Checkboxes, shared `name="q11-12-13"` (`checkbox-options`, `data-limit="2"`) |
| `short_answer` | 37 | **Heterogeneous grab-bag** — see §3.3; includes drag-drop, `<select>`, radio, text inputs, and the 5 empty-body groups |
| `diagram_completion` | 12 | Text inputs under/inside a diagram or flow-chart (`flow-box`, `diagram-input-row/item`); 4 with `<img>` |
| `notes_completion` | 3 | Text blanks in a `<ul>` notes list (`notes-completion`) |
| `flow_chart_completion` | 2 | Text blanks in a `.flow-chart` sequence |
| `classification` | 1 | Drag-drop into `match-dropzone`s; options `A` ambergris only / `B` amber only / `C` both / `D` neither |
| `multiple_choice` | 1 | Checkboxes, `name="q8-9" data-limit="2"` — identical in shape to `multi_choice` |
| **Total** | **660** | |

### 3.2 True IELTS type per group (derived — the mapping the converter should use)

Counts sum to 660. (MC = multiple-choice.)

| True type | Groups | Comes from these `kind` values |
|---|---|---|
| summary-completion | 104 | `summary_completion` 89 · `matching` 10 · `short_answer` 5 |
| true-false-not-given | 84 | `true_false_not_given` 77 (+6 variant-phrase groups) · `yes_no_not_given` 1 (`p1-high-227`, body says TRUE/FALSE) |
| matching-features | 73 | `matching` 53 · `short_answer` 8 · `single_choice` 8 · `table_completion` 3 · `single_choice` 1 more (`p3-low-71`, variant phrasing) |
| matching-information | 72 | `table_completion` 53 · `matching` 12 · `short_answer` 5 · `single_choice` 2 |
| multiple-choice (single answer) | 71 | `single_choice` 68 · `multi_choice` 1 (`p3-high-221`, radios not checkboxes) · `single_choice`→MC 1 (`p3-medium-248`) + 1 (`p3-low-078`, lowercase-letter answers) |
| note-completion | 49 | `sentence_completion` 35 · `short_answer` 8 · `notes_completion` 3 · `table_completion` 2 · `summary_completion` 1 |
| multiple-choice (choose 2/3) | 46 | `multi_choice` 40 (+4 "Choose TWO/THREE correct answers" stem groups) · `multiple_choice` 1 · `multi_choice`→MC2 1 (`p2-high-250`) |
| heading-matching | 35 | `matching` 33 · `short_answer` 1 (`p2-high-201`) · `table_completion` 1 (`p2-low-142`) |
| yes-no-not-given | 49 | `yes_no_not_given` 28 (+21 variant-phrase groups) |
| sentence-completion | 24 | `sentence_completion` 17 · `short_answer` 5 · `summary_completion` 2 |
| matching-sentence-endings | 18 | `sentence_completion` 6 · `short_answer` 5 · `matching` 4 · `single_choice` 3 |
| flow-chart | 10 | `diagram_completion` 8 · `flow_chart_completion` 2 |
| table-completion | 9 | `table_completion` 9 (only 9 of the 68!) |
| short-answer | 9 | `sentence_completion` 7 (+2 stem-question groups) |
| diagram-labelling | 4 | `diagram_completion` 4 (the only 4 groups with `<img>`) |
| classification | 3 | `classification` 1 · `matching` 1 · `single_choice` 1 |
| **Total** | **660** | |

Cross-check vs manifest (per-exam presence, not per-group): heading-matching 35 exams / 35
groups ✓; TFNG 84 / 84 ✓; summary 105 exams / 104 groups; matching-features 66 exams /
73 groups; YNNG 52 / 49; matching-information 52 / 72; table-completion 26 / 9 (!);
sentence-completion 32 / 24; note-completion 42 / 49; short-answer 17 / 9; endings 11 / 18;
flow-chart 8 / 10; diagram-labelling 6 / 4; classification 3 / 3; multiple-choice 105 / 117.
The manifest is a rough per-exam label set — never use it to type an individual group.

### 3.3 Per-kind bodyHtml patterns (what to parse, per kind)

**`matching` (113)** — 5 sub-patterns, told apart by instruction + answer shape:
- *Heading-matching* (33): instruction `Choose the correct heading for each paragraph…`;
  pool `<div class="headings-pool"><strong>List of Headings</strong><div class="pool-items">` with
  `<div class="drag-item" draggable="true" data-heading="i">i. …</div>` (roman numerals i–xi;
  pool sizes 6–11: 6×1, 7×4, 8×10, 9×7, 10×9, 11×1 groups); answers are roman numerals
  (`'viii'`, `'iv'` …). **The drop targets live in the passage** (§4.3), not in this HTML:
  `<div class="paragraph-dropzone dropzone" data-paragraph="A" data-question="q1">`.
  Options are reusable only in the sense the pool is bigger than the question count.
- *Matching-features* (53): instruction `Look at the following statements … and the list of
  people/researchers/scientists … below. Match each statement with the correct …`;
  pool `<div class="options-pool"><div class="pool-items">` with
  `<div class="drag-item" data-option="A">A …</div>` (pool sizes 3–11, mode 4 and 7);
  items `<div class="match-question-item"><p><strong>1</strong> …</p><div class="match-dropzone" data-question="q1">`;
  answers single capital letters. `allowOptionReuse` is `true` in 37 / `false` in 73 of the
  `matching` groups that carry the field — correlate with an "NB You may use any option more
  than once" note rather than trusting the flag alone.
- *Matching-information* (12): instruction `Which paragraph contains the following information?`
  (also `Which section contains…`); two widgets: dropzone items (8 groups) or a
  `<table class="matching-table">` radio grid with paragraph letters as column headers (4 groups).
  Answers single letters A–(up to K).
- *Matching-sentence-endings* (4): instruction `Complete each sentence with the correct ending,
  A–G/H, below.`; sentence stems with `match-dropzone`s; endings pool as `drag-item`s; answers letters.
- *Summary-completion, word/phrase bank* (10): instruction `Complete the summary using the list
  of words/phrases, A–K, below.`; summary text with `<span class="drop-target-summary"
  data-question="qN">` blanks + `<div id="word-options">` with
  `<div class="draggable-word" draggable="true" data-word="…">`. Answers are **letters** in 9
  groups, **words** in 1 (`p3-low-55`: answers `'marketing team'`, `'external design team'` … —
  there `data-word` holds the word itself, so the answer is the dragged word, not its letter).
  See also §3.3 `summary_completion` for the other two bank encodings.

**`summary_completion` (92)** — 3 sub-patterns, all instruction `Complete the summary below…`.
Across all 104 true summary-completion groups the split is: plain text-entry blanks with
word answers 71 · drag-drop word bank with letter answers 18 · drag-drop word bank with word
answers 6 · static word-list with letter answers 9 (see below):
- *Text-entry* (71): summary paragraph with inline `<input type="text" name="qN">` (or
  `class="blank"`) blanks; answers are passage words. Word limit comes from the instruction
  `<p>` (§3.6).
- *Word-bank drag-drop* (18 letter-answers + 6 word-answers in the true-type count): blanks are
  `<span id="qN-target" class="drop-target-summary" data-question="qN">` and the bank is
  `<div id="word-options">` of `.draggable-word` divs. **Two `data-word` encodings exist:**
  `data-word="<the word>"` (answer = word; e.g. `p3-medium-162`) vs `data-word="<letter>"`
  (answer = letter; e.g. `p3-high-184`'s `leadHtml` version, `data-word="A"`).
- *Static word-list + letter input* (9): blanks are `<input type="text" maxlength="1" name="qN">`
  and the options are a static `<div class="word-list"><span><strong>A</strong> courtesy</span>
  …</div>` (no drag attributes). Answers are letters. E.g. `p3-high-174`, `p3-low-166`.

**`single_choice` (85)** — one radio question per `question-item`:
`<div class="question-item"><p><strong>1</strong> stem…</p><div class="radio-options">` with
`<label><input name="qN" type="radio" value="A"> A …</label>` (A–D, sometimes A–E). 70 are true
multiple-choice (single). **Anomalies (15):** 9 are matching-features (8 with instruction
`Look at the following…`, options are people/statements, radio values A–G, plus `p3-low-71`:
`Match each technique with the correct use`), 3 matching-sentence-endings,
2 matching-information (`p3-low-198`: `Which paragraph contains…`, answers lowercase a–h),
1 classification. The other 2 single-choice-kind groups that look anomalous are still MC-single:
`p3-low-078` (`Choose the option (A, B, C, or D)…`, lowercase answers) and `p3-medium-248`
(`Choose the correct answer.`).
**Rule: if the instruction is not `Choose the correct letter…`, re-type by instruction.**

**`true_false_not_given` (83)** — instruction `Do the following statements agree with the
information given in Reading Passage N?` + `<ul><li><strong>TRUE</strong> if the statement
agrees…` legend; per statement `<div class="question-item"><p>…</p><div class="radio-options">`
with radios `TRUE`/`FALSE`/`NOT GIVEN` (values also lowercase `true`/`false`/`not given` in
some exams, e.g. `p1-high-194`; mixed case `True`/`False`/`Not Given` in a few).
**All 83 groups do have radio inputs** (an earlier adjacency-sensitive regex undercounted
them — attribute order varies: `name` may precede `type`). 6 groups use variant phrasing
(`Choose TRUE if the statement agrees…`, bare `TRUE / FALSE / NOT GIVEN` header,
`p3-low-078`: `Write True (T) for correct, False (F) for incorrect…`) — still TFNG.

**`yes_no_not_given` (50)** — same layout as TFNG but instruction `…agree with the views /
claims of the writer…` and radios `YES`/`NO`/`NOT GIVEN` (49 groups; 1 group,
`p1-high-227`, has TRUE/FALSE radios and is really TFNG). 21 groups use variant phrasings
(`Do the following statements agree with the views of the writer…`, `Choose YES if the
statement agrees with the claims of the writer…`, bare `YES / NO / NOT GIVEN` header) —
still YNNG; **TFNG vs YNNG must be decided from the radio values / instruction wording,
never from `kind` or the manifest.**

**`table_completion` (68)** — the most misleading kind name:
- 53 are **matching-information**: `<table class="matching-table">` with paragraph/section
  letters as `<th>` column headers and one radio per cell
  (`<input type="radio" name="qN" value="A">`); instruction `Which paragraph/section contains
  the following information?` (variants: `Which section…`, `Reading Passage N has seven
  sections, A–G. Which section contains…`).
- 3 are matching-features (`Match each of the following research results with the university…`,
  `Look at the following experts…` — table with radio cells, answers letters).
- 1 is heading-matching (`p2-low-142`: `Choose the correct heading for each section…`, table
  + radio cells, answers roman numerals).
- 2 are note-completion (`Complete the notes below…`, `p1-high-240`, `p1-low-47`).
- **Only 9 are true table-completion**: a `<table>` whose cells contain text
  `<input type="text">` blanks (5 use `class="completion-table"`, others plain tables),
  instruction `Complete the table below.`; answers are passage words (8 groups) — plus
  `p3-low-54` q6–q9, whose answers are single-element lists (§2.8). One more (`p1-low-48`)
  is a table with text blanks but no `<table class>` marker — same pattern.

**`sentence_completion` (67)** — instruction decides:
- 35 are **note-completion**: `Complete the notes below.` with a `<div class="notes-completion">`
  `<ul>` hierarchy (`<strong>Appearance</strong>` subheads, `<li>` items, blanks inline as
  `<strong>8</strong> <input type="text" id="q8_input" name="q8">`). Same layout as
  `notes_completion` kind — the two kinds are interchangeable here.
- 17 are true **sentence-completion**: `Complete the sentences below.` — numbered sentences,
  each a `<li>`/`<p>` with one text blank.
- 7 + 2 are **short-answer**: `Answer the questions below.` / bare question stems
  (`8 What group of consumers were specifically targeted…?`, `p1-low-116`, `p3-high-164`).
- 6 are **matching-sentence-endings** (`Complete each sentence with the correct ending…`).

**`multi_choice` (46) / `multiple_choice` (1)** — same IELTS type, two kind spellings:
- 40 (+4) are **choose-2/3**: instruction `Choose TWO/THREE letters, A–F.` (also `Choose TWO
  correct answers.` / `Choose THREE correct answers.` + a `Which TWO/THREE…?` stem);
  one shared option list, `<input type="checkbox" name="q11-12-13" value="A">`
  (name is the joined qids; `data-limit="2"`/`"3"` on the container in 16 groups);
  **each internal question holds ONE letter** (`q11='C', q12='D', q13='E'`) — i.e. the group
  is N sub-questions sharing one checkbox list. The 2 list-answers (§2.8) are the same
  pattern collapsed into one internal question.
- 1 is multiple-choice-single (`p3-high-221`: radios, `Choose the correct letter, A, B, C,
  or D.` — mislabelled kind).
- 4 are "Choose TWO/THREE correct answers" groups whose stems end in `?` and were initially
  bucketed as short-answer (`p1-medium-247`, `p2-medium-245`, `p2-medium-248` ×2) — they are
  checkbox choose-2/3 groups.

**`short_answer` (37)** — grab-bag; every group must be re-typed by instruction/widget:
- 14 text-input groups are genuinely text-answer tasks, split by instruction into
  note-completion (8), sentence-completion (5), summary-completion (…see table §3.2).
  In full: note 8 · sentence 5 · heading 1 · features 8 · information 5 · summary 5 ·
  endings 5 (see §3.2 row for `short_answer`).
- 6 groups use **`<select>` dropdowns** (`<select id="qN" name="qN"><option value="">-- Select
  --</option><option value="A">A</option>…`) — all in the 18 `bodyHtml`-style exams
  (`p2-low-222` ×2, `p2-low-96`, `p3-low-078`, `p3-low-219`, `p3-low-74`): matching-information
  (letter per paragraph), matching-features, or sentence-endings. Option values are the
  letters; the question stem sits in a `<div id="qN-section">` with `<a id="qN-anchor">`.
- 10 groups use **drag-drop** (`match-dropzone`/`dropzone` in bodyHtml): heading-matching (1),
  matching-information (4), matching-features (3), sentence-endings (3), matching-dates (1,
  `p3-low-198`: `Match each date with the correct event, A–J`).
- 1 group (`p3-low-100`) has endings with plain text (no widget markers beyond the stem text).
- 5 groups have **empty `bodyHtml`** — content lives in `leadHtml` (§3.5).
- 1 group (`p3-medium-162`) is a **mega-group**: one `short_answer` group whose `bodyHtml`
  contains all three task sections as nested `<div class="question-group" id="q1-31-section">`
  / `q6-36-section` / `q11-40-section` (MC radios → summary drag-drop → YNNG radios).
  The converter must split nested `.question-group` divs into sub-tasks.

**`diagram_completion` (12)** — instruction decides, not the kind:
- 4 are **diagram-labelling** (`Label the diagram below.` / `Complete the diagram below.`):
  `<div class="diagram-container"><img src="media/…">` + `<div class="diagram-inputs">` rows
  `<label for="q14_input"><strong>14</strong></label><input type="text" id="q14_input" name="q1">`.
  **These are the only 4 groups in the whole corpus with an `<img>`** (§5).
- 8 are **flow-chart**: `Complete the flow-chart below.` with `.flow-box` / `.flow-arrow` (`⬇`)
  / `.flowchart-box` divs and inline `<input class="blank" type="text" name="qN">` blanks;
  no image. (`p1-low-53` is a flow-chart-shaped group whose first `<p>` is only the word-limit
  line — classified by its `.flow-box` structure and manifest `flow-chart` type.)
- Word limits: `ONE WORD ONLY` / `NO MORE THAN TWO WORDS (AND/OR A NUMBER)`.

**`notes_completion` (3)** — all true note-completion: `Complete the notes below.` +
`<div class="notes-completion"><h5>…</h5><ul><li>… <strong>1</strong> <input class="blank"
name="q1" type="text"> …</li>` (nested `<ul>` for sub-points). Identical layout to the
35 note-completion groups hiding under `sentence_completion`.

**`flow_chart_completion` (2)** — both true flow-chart: `Complete the flow-chart below.` /
`Complete the flow-chart.`; `.flow-chart` div with `<p>` steps and inline blanks
(`.flow-node`, `.flow-branch` in `p1-medium-247`); no image.

**`classification` (1)** — `p1-low-127`: `Classify the following statements as referring to`
+ `<ul class="classification-options"><li><strong>A</strong> ambergris only</li>…` +
`Drag and drop the correct option into the boxes` + `match-dropzone`s; answers letters,
`allowOptionReuse: true`. Two more classification groups hide under `matching` (1) and
`single_choice` (1) kinds with the same instruction.

### 3.4 Word-limit phrases (free-text tasks)

Extracted from the instruction `<p>` of every group (counts = groups). The converter should
parse these into a `wordLimit` (max words, and/or number allowed):

| Phrase | Groups |
|---|---|
| `Choose ONE WORD ONLY from the passage for each answer.` | 94 |
| `Choose NO MORE THAN TWO WORDS from the passage for each answer.` | 31 |
| `Choose NO MORE THAN THREE WORDS from the passage for each answer.` | 12 |
| `Choose ONE WORD AND/OR A NUMBER from the passage for each answer.` | 7 (+1 without trailing period) |
| `Choose NO MORE THAN TWO WORDS AND/OR A NUMBER from the passage for each answer.` | 7 (+1 with spaces: `AND / OR`) |
| `Choose NO MORE THAN THREE WORDS AND/OR A NUMBER from the passage for each answer.` | 3 |
| `Choose NO MORE THAN TWO WORDS from paragraphs C, D and E for each answer.` | 1 |

Variants to normalise: trailing period present/absent; `AND/OR` vs `AND / OR`; en-dash vs
hyphen in `Questions X–Y` headings (both occur, e.g. `Questions 1-7` vs `Questions 1–7`).

### 3.5 Structural edge cases the converter must handle

1. **Content in `leadHtml`, not `bodyHtml` (5 exams, all single-group `short_answer`):**
   `p3-high-184`, `p3-medium-179`, `p3-medium-183`, `p3-medium-185`, `p3-medium-191`.
   `bodyHtml` is `""`; `leadHtml` (6,692–11,569 chars) holds `<h2>Questions</h2>` + 3 nested
   `<div class="question-group" id="qN-…-section">` sub-tasks (e.g. YNNG → summary word-bank →
   MC). **Rule: if `bodyHtml` is empty, parse `leadHtml` as the question HTML; always
   concatenate `leadHtml + bodyHtml` before parsing, and split nested `.question-group` divs.**
2. **Mega-group in `bodyHtml` (1 exam):** `p3-medium-162` — same nested-`.question-group`
   pattern inside `bodyHtml` (3 sub-tasks, 14 questions). Same rule as (1) applies.
3. **Input `id` vs `name`:** text inputs use `id="q<DISPLAY>_input"` (display number, e.g.
   `q37_input`) but `name="q<INTERNAL>"` (e.g. `q11`). **Always key answers by `name`, never by
   `id`.** The same split occurs in diagram groups (`id="q14_input" name="q1"`).
4. **Group div ids** are display numbers joined with `-`: `id="q1-2-3-4-anchor"` (most common),
   variants `-anchor-right` (3 groups), `-group` suffix (3), `q1-q2-q3-…-anchor` (internal-id
   style, 14 groups), no id at all (101 groups). Do not parse ids for question identity —
   use `questionIds` + input `name`s.
5. **Anchor tags:** `<a id="qN-anchor">` appears before blanks in flow-chart groups and
   `<div id="qN-section">` wrappers in `<select>`-style groups. Ignorable markers.
6. **Checkbox group naming:** multi-select groups share one `name` across the group's
   questions (`name="q11-12-13"`, `name="q8-9"`); `data-limit` (when present) gives the
   pick-count. Each `questionId` still takes exactly one letter in `answerKey`.

### 3.6 Unclassified groups

**None.** After the variant-phrase rules in §3.4/§3.5, all 660 groups classify into the 15
IELTS types (§3.2). The 30 groups that a first-pass phrase matcher misses are listed here so
the converter's rules cover them (they are *classifier* edge cases, not data gaps):

- YNNG variant phrasing (21): `p3-high-15`, `p3-high-150`, `p3-high-173`, `p3-high-180`,
  `p3-high-204`, `p3-high-206`, `p3-high-212`, `p3-high-221`, `p3-high-229`, `p3-high-32`,
  `p3-low-166`, `p3-low-190`, `p3-low-198`, `p3-low-74`, `p3-low-78`, `p3-low-85`,
  `p3-low-95`, `p3-low-98`, `p3-medium-154`, `p3-medium-248` (yes_no group),
  `p3-high-…` — all `Do the following statements agree with the views/claims of the writer…`
  or bare `YES / NO / NOT GIVEN` header or `Choose YES if…`.
- TFNG variant phrasing (6): `p1-high-101` (`…agree with the views of the writer…` +
  TRUE/FALSE radios), `p1-medium-249`, `p1-medium-251` (`Choose TRUE if…`),
  `p2-high-236`, `p3-high-218` (bare `TRUE / FALSE / NOT GIVEN` header),
  `p3-low-078` (`Write True (T) for correct, False (F) for incorrect, and Not Given…`).
- Multiple-choice choose-2 (1): `p2-high-250` (`Choose TWO correct answers.`).
- Matching-features (1): `p3-low-71` (`Look at the list of techniques … Match each technique
  with the correct use, A, B, C or D`).
- Multiple-choice single (1): `p3-medium-248` single_choice group (`Choose the correct answer.`).


---

## 4. Passage HTML spec — `passage.blocks[0]`

### 4.1 Envelope (identical in all 239 exams)

- Exactly **one** block per exam. `blockId` is always `"passage-main"`.
- `kind: "html"` in 221 exams → field is `html`. `kind: "text"` in 18 exams → field is
  `bodyHtml` instead (exams: `p1-high-194`, `p1-high-200`, `p1-high-211`, `p1-high-216`,
  `p1-low-223`, `p2-high-201`, `p2-low-222`, `p2-medium-209`, `p2-medium-213`,
  `p2-medium-217`, `p3-high-204`, `p3-high-206`, `p3-high-212`, `p3-low-078`,
  `p3-low-198`, `p3-low-219`, `p3-low-999`, `p3-medium-197` — the same 18 exams missing
  `sourceRefs`/`audit`). **The `text` blocks are still HTML** (same `<h2>`/`<p>`/`<h3>`
  structure, just no dropzones and no `<strong>` letter labels); the converter should read
  `block.html or block.bodyHtml` uniformly.
- Length: 3,494–10,624 chars.

### 4.2 Fixed skeleton (in order)

```
<h2>READING PASSAGE 1|2|3</h2>            (all 239 have exactly one <h2>; its text is "READING PASSAGE N"
                                           in 213 — 211 plain, 2 with an embedded
                                           `<span id="timer">00:00</span>`; in the other 26 the
                                           <h2> IS the passage title, e.g. "Bovids", "Yawning",
                                           "Whale Culture" — in those exams there is no separate
                                           "READING PASSAGE N" header)
<p>You should spend about 20 minutes on Questions X–Y, which are based on Reading Passage N …</p>
                                           (219/239; 20 exams have no such intro <p>.
                                           Dash varies: "Questions 1–13" vs "Questions 27-40".)
<h3><passage title></h3>                   (211/239 have exactly one <h3>; 28 have none —
                                           title then comes only from meta/manifest)
[<h4><em>subtitle / standfirst</em></h4>]  (95 passages have <h4>; usually 1 italic subtitle,
                                           e.g. "Katherine Mansfield was a modernist writer…";
                                           a few have 4–8 <h4> section subheads inside the body)
<p>…body paragraphs…</p>                   (letter-labelled or plain, §4.3)
<div class="empty-space"></div>           (192/239 — trailing spacer, strip)
</section>                                 (stray closing tag, no matching <section> opener —
                                           present in most passages; strip)
<div id="divider"></div>                  (209/239 — trailing divider, strip)
```

Tags occurring anywhere in passages (count = passages containing the tag):
`p` 239 · `h2` 239 · `h3` 211 · `div` 209 · `strong` 109 · `h4` 95 · `em` 49 · `span` 34 ·
`i` 9 · `h5` 6 · `br` 3 · `small` 1 · `sub` 1 · `hr` 1.
**No `<img>` in any passage (0/239). No `<ul>`/`<ol>`/`<table>` in any passage.**
No `&amp;`/`&quot;`-style entities (0 hits); `&nbsp;` appears in 16 passages.
Unicode: curly quotes (“ ”), en/em dashes, `–` in ranges.

### 4.3 Paragraph letter labels (A–H) — three situations

1. **Labelled paragraphs (97 passages):** each body paragraph begins
   `<p><strong>A</strong> The story of tea began…` — letter counts per passage: 5 ×7, 6 ×24,
   7 ×32, 8 ×25, 9 ×8, 10 ×1. (142 passages have **no** `<strong>`-letter paragraphs at all —
   plain `<p>` text with no letter markers. The converter must not assume labels exist;
   it can synthesise A, B, C… by paragraph order when absent.)
2. **Heading-matching dropzones (30 passages):** when the exam has a heading-matching group,
   each paragraph is wrapped:
   ```html
   <div class="paragraph-wrapper" id="q1-anchor">
       <div class="paragraph-dropzone dropzone" data-paragraph="A" data-question="q1">
           <span class="paragraph-label">Paragraph A (Q1):</span>
           <div class="dropped-items"></div>
       </div>
       <p><strong>A</strong> The story of tea began …</p>
   </div>
   ```
   **Strip the whole `.paragraph-dropzone` div** (it is an answer widget: label + empty
   `.dropped-items` container). Keep the following `<p>`. Three markup variants exist —
   the converter must strip all of them:
   - `class="paragraph-dropzone dropzone" data-paragraph="A" data-question="q1"` (26 passages;
     label `Paragraph A (Q1):`); letters A–H (one passage, `p3-low-163`, starts at B).
   - `class="paragraph-dropzone dropzone match-dropzone" data-section="A" id="q1-dropzone"
     data-question="q1"` (label `Section A (Q14):` — "Section" not "Paragraph";
     `p2-low-41`, `p2-medium-22`).
   - `class="paragraph-dropzone match-dropzone" data-section="A" …` (no `dropzone` class;
     `p2-low-49`).
   - `class="paragraph-heading-match-dropzone match-dropzone" data-question="q1"` — **no
     letter attribute at all** (label `Paragraph A (Q27):` inside a
     `<span class="paragraph-heading-label">`; `p3-low-97`). Letter must be recovered from
     the label span text or the following `<p><strong>A</strong>`.
   - Dropzone exams are exactly the 30 listed in the scan (all have a `matching` group):
     `p1-high-01`, `p1-high-118`, `p2-high-120`, `p2-high-123`, `p2-high-124`, `p2-high-130`,
     `p2-high-137`, `p2-high-14`, `p2-high-16`, `p2-low-103`, `p2-low-135`, `p2-low-240`,
     `p2-low-41`, `p2-low-49`, `p2-low-75`, `p2-low-87`, `p2-medium-10`, `p2-medium-121`,
     `p2-medium-129`, `p2-medium-144`, `p2-medium-58`, `p2-medium-86`, `p3-high-157`,
     `p3-high-167`, `p3-low-163`, `p3-low-175`, `p3-low-28`, `p3-low-97`, `p3-medium-169`,
     `p3-medium-22`.
   - `data-question="qN"` on the dropzone maps it to the internal question id; the
     `questionDisplayMap` gives the printed number. **Note the label's `(Q1)` uses the
     internal number, not the display number** (in P2/P3 exams the label says e.g.
     `(Q14)` for `q1` — actually it says `(Q14)` where 14 is the display number; verified:
     `p2-low-41` label is `Section A (Q14):` for `data-question="q1"` — display number.
     Treat label numbers as display numbers.)
3. **Inline emphasis:** `<strong>` inside body text (109 passages — mostly the paragraph
   letters above, plus emphasised words/phrases); `<em>` in 49 passages (book titles,
   foreign words, the `<h4>` subtitles); `<i>` in 9. Keep as attributed text in the native
   reader; strip nothing except the dropzone divs and trailing junk.

### 4.4 What the converter must do with passage HTML

1. Read `block.html or block.bodyHtml`.
2. Drop `<h2>READING PASSAGE N</h2>` (or keep as a section header — the app knows the
   category already) and the `You should spend about 20 minutes…` intro `<p>`.
3. Keep `<h3>` title (fall back to `meta.title` when absent — 28 exams) and `<h4>`/`<h5>`
   subtitles/subheads as styled text.
4. **Remove** every `.paragraph-dropzone` / `.paragraph-heading-match-dropzone` /
   `.match-dropzone` div inside the passage (all 4 variants above), plus trailing
   `<div class="empty-space">`, stray `</section>`, `<div id="divider">`.
5. Split body into paragraphs on `<p>`; take the leading `<strong>X</strong>` as the
   paragraph letter when present, else assign letters sequentially (A, B, C…).
6. Convert remaining inline `<strong>`/`<em>`/`<i>` to attributed spans; there are no
   lists, tables or images to handle.

---

## 5. Media — `assets/generated/reading-exams/media/` (5 files, 4 exams)

| File | Size / dims | Referenced by | How referenced | Question type |
|---|---|---|---|---|
| `p2-high-134-roller-coaster-diagram.png` | 449,178 B · 1027×800 PNG | `p2-high-134` (diagram_completion, Q14–16) | `<img src="media/p2-high-134-roller-coaster-diagram.png" alt="Diagram of a roller coaster lifting mechanism" style="max-width: 100%; … max-height: 420px; …">` inside `<div class="diagram-container">` | diagram-labelling |
| `p3-high-156-elephant-communication.png` | 222,254 B · 1280×562 PNG | `p3-high-156` (diagram_completion, Q28–31) | `<img class="diagram-image--elephant" loading="lazy" src="media/p3-high-156-elephant-communication.png" alt="Diagram of an elephant's head and features for seismic communication" …>` inside `<div class="diagram-container diagram-container--elephant">` | diagram-labelling |
| `p3-low-175-termite-mound-diagram.png` | 126,706 B · 1030×370 PNG | `p3-low-175` (diagram_completion, Q34–37) | `<img src="media/p3-low-175-termite-mound-diagram.png" alt="Termite mound: top permits 37 __; network of 34 __ gives a constant 35 __ supply and maintains a limited temperature range; cellar controls 36 __ levels; innermost chamber contains the nest." …>` | diagram-labelling. **Note: the `alt` text itself leaks the question structure** (blank numbers + hints) — useful as a fallback label map, but the `answerKey` is authoritative |
| `p3-low-175-termite-mound-diagram.svg` | 2,190 B SVG | **nothing** — no reference in any of the 239 exam files, the manifest, or anywhere else in the zip (grep-verified) | — | — (orphan; bundle it or drop it — it is unused upstream) |
| `p3-low-54-fish-diagram.avif` | 24,816 B AVIF | `p3-low-54` (diagram_completion, Q36–40) | `<img src="media/p3-low-54-fish-diagram.avif" alt="Diagram showing a fish's features for mobility, stability and combating drag resistance">` inside `<div class="diagram-image-wrapper">` within `<div class="diagram-layout-container">` (side-by-side layout: image left, inputs right) | diagram-labelling |

Facts for the converter:
- Only **4 of 239 exams** use an image, and only **diagram-labelling** uses them
  (flow-chart groups never have images — their "diagram" is pure HTML boxes/arrows).
- All references are plain `<img src="media/<filename>">` (relative to
  `assets/generated/reading-exams/`), with descriptive `alt` text. No `<object>`, no
  `<picture>`, no CSS backgrounds, no base64. Copy the 4 used files into the app bundle
  (convert the AVIF to PNG if the target iOS version needs it — AVIF is supported from
  iOS 16; the file is only 25 KB).
- The diagram inputs are **not** overlaid on the image: they are a separate numbered list
  below (or beside) it, keyed by display number in the `<label>` and internal id in
  `name="qN"`. The native UI can show image + numbered text fields; no coordinate mapping
  exists in the data (the image has no labelled callouts in markup).
- The termite `.svg` (2 KB) is unreferenced — almost certainly a leftover from generation.
  Safe to ignore.

---

## 6. `questionDisplayMap` / `questionOrder` — converter verdict

- `questionOrder`: redundant (== concatenated `questionIds`). Regenerate; don't store.
- `questionDisplayMap`: **required**. It is the only structured source of printed question
  numbers (1–13 / 14–26 / 27–40, with the anomalies in §2.7). Store per question as
  `displayNumber: String` (not Int — `"38-40"` exists). Use it for: on-screen question
  numbers, `<h4>Questions X–Y</h4>` headings (or re-derive ranges from the map), and
  resolving `id="q<display>_input"` attributes. The 26-question `p3-low-078` (display
  1–26 in a P3 exam) and the 16-question P2 exams (display up to 29/32) prove the map
  cannot be computed from category + index.

---

## 7. Data-quality issues to carry into the converter (checklist)

1. `kind` ≠ IELTS type (§3.0–3.2). Classify per group from instruction + widget + answers.
2. Manifest `questionTypes` is a per-exam set in arbitrary order; `questionTypeDetails`
   variants can disagree with the group HTML (e.g. `short-answer: option_mapping`).
   `p1-high-227`'s manifest says TFNG while its kind says YNNG — the body HTML (TRUE/FALSE)
   is right.
3. `frequency` has 5 spellings in the manifest (`low` vs `低频`); `meta.frequency` is
   normalised (`high`/`medium`/`low`). `difficultyScore` is `null` in 53 exams.
4. `hasPdf: false` but `pdfFilename` non-empty in 11 exams; no PDFs are bundled at all.
5. Answer case is unnormalised (lowercase letters, `true`/`false`, `True`/`False`,
   `yes`/`no`); always uppercase+trim before comparing. 31 list-answers = alternatives,
   except 2 multi-select letter-sets.
6. 5 exams hide all question HTML in `leadHtml` (empty `bodyHtml`); 1 exam (`p3-medium-162`)
   nests all 3 tasks in one `bodyHtml`. Parse `leadHtml + bodyHtml` and split nested
   `.question-group` divs.
7. Input `id` uses display numbers, `name` uses internal ids — key everything by `name`.
8. Option-bank encodings vary 3 ways (drag-drop with `data-word` = word *or* letter;
   static `.word-list` + `maxlength="1"` input; plain text input). The word list must be
   parsed from whichever encoding is present; 9 letter-answer summary groups have the list
   only as a static `.word-list` div.
9. Heading-matching drop targets live in the *passage* HTML (4 markup variants, §4.3) —
   strip them from the passage and pair them with the headings pool by `data-question`.
10. `p3-low-219 q12` displays as `"38-40"` with a 3-letter list answer; `p3-low-078` is a
    26-question P3 exam numbered 1–26; `p2-low-96` display numbers run 17–32.
11. `allowOptionReuse` is a hint, not a rule (110 `matching` groups carry it; the "NB You
    may use any option more than once" text is the ground truth).
12. `audit.matchConfidence == 0` for 67 `shui_only` exams — lowest-verification tier;
    consider flagging these in the app or for Phase 2 explanation coverage.
13. The termite `.svg` is orphaned; the 4 used images are plain `<img src="media/…">`.

---

## Appendix A — Per-kind → true-type matrix (groups)

Rows = `kind`, columns = true type. (H=head­ing-matching, F=matching-features,
I=matching-information, E=matching-sentence-endings, C=classification, S=summary-completion,
N=note-completion, Se=sentence-completion, T=table-completion, Fl=flow-chart,
D=diagram-labelling, Sh=short-answer, M1=multiple-choice single, M2=multiple-choice choose-2/3,
TF=true-false-not-given, YN=yes-no-not-given.)

| kind | H | F | I | E | C | S | N | Se | T | Fl | D | Sh | M1 | M2 | TF | YN | total |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| matching | 33 | 53 | 12 | 4 | 1 | 10 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 113 |
| summary_completion | 0 | 0 | 0 | 0 | 0 | 89 | 1 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 92 |
| single_choice | 0 | 9 | 2 | 3 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 70 | 0 | 0 | 0 | 85 |
| true_false_not_given | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 83 | 0 | 83 |
| table_completion | 1 | 3 | 53 | 0 | 0 | 0 | 2 | 0 | 9 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 68 |
| sentence_completion | 0 | 0 | 0 | 6 | 0 | 0 | 35 | 17 | 0 | 0 | 0 | 9 | 0 | 0 | 0 | 0 | 67 |
| yes_no_not_given | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 49 | 50 |
| multi_choice | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 45 | 0 | 0 | 46 |
| short_answer | 1 | 8 | 5 | 5 | 0 | 5 | 8 | 5 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 37 |
| diagram_completion | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 8 | 4 | 0 | 0 | 0 | 0 | 0 | 12 |
| notes_completion | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 3 |
| flow_chart_completion | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 2 |
| classification | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 |
| multiple_choice | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 1 |
| **Total** | **35** | **73** | **72** | **18** | **3** | **104** | **49** | **24** | **9** | **10** | **4** | **9** | **71** | **46** | **84** | **49** | **660** |

Notes on the matrix: `single_choice`→F is 8+1 variant (`p3-low-71`); `single_choice`→M1 is
68+2 (`p3-medium-248`, `p3-low-078`); `sentence_completion`→Sh is 7+2 stem groups;
`multi_choice`→M2 is 40+4 stem groups+1 (`p2-high-250`); `yes_no_not_given`→TF is `p1-high-227`.
