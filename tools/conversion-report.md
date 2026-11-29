# IELTS Atlas — exam data conversion report

Source: IELTS-practice v0.6.3.2 (`/tmp/ielts-zip`, read-only).
Converter: `tools/convert_exams.py`. Output: `IELTSAtlasApp/Exams.json`.

## Coverage

- Exams: **239/239**
- Groups: **660/660**
- Questions: **3209/3209**
- Questions with an answerKey entry: **3209/3209**
- Groups with a derived true type: **654 single-type + 6 mixed** (the 6 mixed groups split into 19 typed sub-tasks, so 673 typed units in total)

## Derived true types (per group; mixed groups counted via sub-tasks)

| Type | Groups/sub-tasks |
|---|---|
| summary-completion | 104 |
| true-false-not-given | 86 |
| multiple-choice-single | 78 |
| matching-features | 74 |
| matching-information | 72 |
| yes-no-not-given | 52 |
| note-completion | 49 |
| multiple-choice-choose-2-3 | 46 |
| heading-matching | 35 |
| sentence-completion | 24 |
| matching-sentence-endings | 18 |
| flow-chart | 10 |
| short-answer | 9 |
| table-completion | 9 |
| diagram-labelling | 4 |
| classification | 3 |

Reconciliation with the phase-1 archaeology matrix (660 groups): the archaeology counted each of the 6 multi-task groups once, while this converter emits their 19 sub-tasks individually, so the typed-unit total is 673 = 660 − 6 + 19. The 6 multi-task groups are: p3-high-184 group-1 (yes-no-not-given, summary-completion, multiple-choice-single), p3-medium-162 group-1 (multiple-choice-single, summary-completion, yes-no-not-given), p3-medium-179 group-1 (matching-information, multiple-choice-single, true-false-not-given), p3-medium-183 group-1 (matching-features, multiple-choice-single, summary-completion, multiple-choice-single), p3-medium-185 group-1 (multiple-choice-single, summary-completion, yes-no-not-given), p3-medium-191 group-1 (multiple-choice-single, true-false-not-given, matching-features).

## Answer-key fix (verified data bug)

- `p1-low-34` q11: upstream key `'4/four'` can never be answered correctly (the upstream comparator treats it as one token). Fixed to `["4", "four"]` (alternatives).

## Multi-blank questions (one question, several input fields)

These questions have one `questionId` but two text fields in the source HTML; the answer key is a list of the same length, and the fields are the list's parts in order (upstream scores them by order-insensitive set equality against the key). The JSON keeps one `blank` segment per field, all with the same `questionId`.

- p3-low-187: group-2 q7 has 2 blanks for list key ['breathing', 'eating']
- p3-low-83: group-2 q8 has 2 blanks for list key ['inspiration', 'elaboration']

## Explanations

- Exams with no explanation file: 1 — p3-low-240: no explanation file upstream
- Exams with zero explanation sections: 22 (21 with files + p3-low-240, which has no file) — p2-low-08, p2-high-14, p2-low-51, p3-low-54, p3-low-56, p2-low-62, p2-low-65, p3-low-74, p2-low-75, p3-low-76, p3-low-83, p3-low-85, p3-low-88, p3-low-97, p3-low-100, p2-low-103, p2-low-148, p3-medium-169, p2-low-222, p3-low-078, p1-high-231, p3-low-240
- Exams with empty passageNotes: 15 (14 with files + p3-low-240) — p2-low-240, p1-high-240, p2-low-242, p3-low-240, p3-medium-241, p2-medium-243, p3-medium-244, p2-medium-245, p1-medium-246, p1-medium-247, p2-medium-248, p3-medium-248, p1-medium-249, p2-high-250, p1-medium-251
- Questions with no explanation item: **368/3209** across 36 exams (expected upstream gaps, not failures; 354 among the 238 exams with files + all 14 of p3-low-240's questions):
  - 313 in exams with no explanation sections at all (genuinely absent upstream: the 21 exams with files but zero sections + p3-low-240).
  - 33 multiple-choice choose-2/3 items in exams that do have sections: their explanation exists as the section's `text` (one block explaining a pair/triple, e.g. '答案 14：A … 答案 15：D'), but the converter does not split such blocks into per-question items, so they are absent from `byQuestion`. The app should show the section text for these questions.
  - 22 other parse misses (p2-medium-10 heading-matching q1–q7, p2-low-102 q1–q13, p3-low-166 q14, p3-medium-183 q13): the section text is present but the per-question items could not be mapped; same fallback applies.
  - p2-low-08: 16 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14, q15, q16)
  - p2-high-09: 8 missing (q1, q2, q3, q4, q5, q6, q7, q8)
  - p2-medium-10: 7 missing (q1, q2, q3, q4, q5, q6, q7)
  - p2-high-14: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-high-15: 3 missing (q9, q10, q11)
  - p2-low-51: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-54: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-56: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p1-medium-57: 3 missing (q9, q10, q11)
  - p2-low-62: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p2-low-65: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-74: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p2-low-75: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-76: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-83: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-85: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-88: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-97: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-low-100: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p2-low-102: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p2-low-103: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p1-high-118: 3 missing (q11, q12, q13)
  - p2-low-122: 2 missing (q12, q13)
  - p2-high-123: 2 missing (q8, q9)
  - p2-high-131: 2 missing (q8, q9)
  - p2-high-133: 4 missing (q7, q8, q9, q10)
  - p2-low-142: 2 missing (q12, q13)
  - p2-low-143: 4 missing (q7, q8, q9, q10)
  - p2-low-148: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-166: 1 missing (q14)
  - p3-medium-169: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)
  - p3-medium-183: 1 missing (q13)
  - p2-low-222: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-078: 26 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14, q15, q16, q17, q18, q19, q20, q21, q22, q23, q24, q25, q26)
  - p1-high-231: 13 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13)
  - p3-low-240: 14 missing (q1, q2, q3, q4, q5, q6, q7, q8, q9, q10, q11, q12, q13, q14)

## Media

- `p2-high-134-roller-coaster-diagram.png` → `Media/p2-high-134-roller-coaster-diagram.png` (copied as-is)
- `p3-high-156-elephant-communication.png` → `Media/p3-high-156-elephant-communication.png` (copied as-is)
- `p3-low-175-termite-mound-diagram.png` → `Media/p3-low-175-termite-mound-diagram.png` (copied as-is)
- `p3-low-54-fish-diagram.avif` → `Media/p3-low-54-fish-diagram.png` (converted AVIF → PNG)
- `p3-low-175-termite-mound-diagram.svg` is an unreferenced orphan; not bundled.

## Spot checks (verified by hand against the JSON)

- p1-high-01 (A Brief History of Tea, P1): passage = 8 paragraphs lettered A–H (title + intro present); group-1 heading-matching: pool i–x with correct heading texts, items q1–q8 mapped to paragraphs A–H; group-2 matching-features: pool A–G countries (China, Japan, Portugal, Holland, France, England, Russia) with 5 statement stems; answerKey q1–q13 correct (q1='viii', q9='D'); explanations present for all 13 questions, 8 passageNotes.
- p1-low-34 (The Slow Food Organization, P1): passage = 6 unlabelled paragraphs (letter null — correct, no letters upstream); group-1 TFNG with choiceSet TFNG and 6 statements; group-2 table-completion: headers ['', 'Taste', 'Quantities sold', 'Cost'], blanks q7–q9 in cells, wordLimit ONE WORD ONLY; group-3 short-answer stems q10–q13 (wordLimit ONE WORD AND/OR A NUMBER); q11 key is the fixed ['4', 'four']; explanations present for all 13 questions, 6 passageNotes.
- p3-medium-162 (Jean Piaget, P3): passage = 12 unlabelled paragraphs; group-1 is the mixed mega-group, split into 3 sub-tasks: multiple-choice-single q1–q5 (display 27–31, stems + options A–D), summary-completion q6–q10 (display 32–36, word bank of 9 words with letter labels A–I, blank segments in the summary text), yes-no-not-given q11–q14 (display 37–40, choiceSet YNNG); answerKey and displayMap 27–40 correct; explanations present for all 14 questions, 11 passageNotes.

## Gaps (whitelisted, non-fatal)

- p3-low-240: no explanation file upstream
