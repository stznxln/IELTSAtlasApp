# IELTS Atlas — native iOS app (v3)

100% native SwiftUI reading-practice app for IELTS. **No embedded browser,
no scripting engine, no network at runtime.** The passage, questions,
answers, explanations and diagrams are all bundled as data and rendered
with native controls.

## What it is

- **题库 (Library):** 239 reading passages (P1 74 / P2 78 / P3 87) with search
  and filter chips (全部/P1/P2/P3, 全部/高频/中频/低频). Rows show the title,
  category, frequency, difficulty, question-type tags, done state and best score.
- **Reader (the core):** fullscreen native passage (lettered paragraphs A–H
  where present), a floating blue **题目** button opening the questions as a
  floating card over the passage (swipe left on the passage to open, swipe
  right on the card to close), question-number navigation inside the card,
  native top bar (返回 / title / 60-minute countdown / 提交). Every one of
  the 16 question types gets a proper native control (see below).
- **Score:** total correct/total, per-question list (your answer vs correct
  answer, Chinese explanation with section-text fallback), and 定位 — tap a
  question to jump back to the reader at its paragraph, highlighted briefly.
- **精读 (Review):** reopen a finished exam from its record or from the
  library — passage + your answers + correct answers + explanations inline,
  no timer, no submit.
- **套题 (Suite):** one random unpractised exam per category P1 → P2 → P3
  (falls back to the full pool when a category is fully practised), or three
  hand-picked exams. Three sequential reader sessions share one 3,600 s
  countdown and one combined score screen at the end.
- **记录 (Records):** history list plus statistics — overall accuracy,
  P1/P2/P3 accuracy, per-question-type accuracy (weakest first), trend.
- **我的 (Profile):** About, records export (JSON) / import (merge by
  record id, no duplicates) / clear all.

No listening (upstream listening is an empty shell) and no PDF feature
(neither exists in the data).

## Data flow

```
upstream release ZIP v0.6.3.2
  → tools/convert_exams.py --zip-dir <unzipped> --out IELTSAtlasApp/Exams.json --media-dir IELTSAtlasApp/Media
  → IELTSAtlasApp/Exams.json (239 exams, 660 groups, 3,209 questions, ~9.5 MB)
  → app loads it from the bundle at launch (background queue)
```

The committed `Exams.json` / `Media` are a reference copy; CI regenerates
them from the official ZIP (SHA-256 verified) on every build. See
`tools/SCHEMA.md` for the exact JSON schema and `tools/conversion-report.md`
for coverage and gaps (one exam, `p3-low-240`, has no explanations; 368
questions lack a per-question explanation item — the app shows the owning
section text as a fallback, or "暂无本题解析").

## Scoring

A faithful Swift port of the upstream comparator (`notes/phase1-scoring.md`):
boolean synonyms (YES ≡ TRUE, NO ≡ FALSE, NG → "not given"; bare N is
FALSE, so the app offers NG, not N), punctuation-stripped loose fallback,
single-letter strictness, digits-only numbers (no number↔word map), no
spelling tolerance, word limit shown as a hint but never enforced, partial
credit only for the two multiple-choice-choose-2-3 shapes (over-selection
zeroes a split group). No band scores exist upstream, so the app shows raw
counts (x/13 per passage, x/40 per test).

## Timer

- Single passage: 60-minute countdown; at zero an alert offers 提交 now or
  keep going (warn mode — no forced auto-submit).
- Suite: one shared 60-minute countdown across all three passages; at zero
  the current passage auto-submits.

## Question types → native controls

| Type | Control |
|---|---|
| true-false-not-given / yes-no-not-given | 3-way segmented choice |
| multiple-choice-single | option list (radio) |
| multiple-choice-choose-2-3 | checkbox list, howMany shown; over-selection zeroes the group at score time and warns in UI |
| heading-matching / matching-features / matching-information / matching-sentence-endings / classification | tap-to-assign picker (roman numerals i–x stay lowercase) |
| summary / note / sentence / table / flow-chart completion | text fields in native rows/cells; word-limit hint as placeholder |
| diagram-labelling | bundled diagram image above its blanks |
| short-answer | text fields |
| word-bank completion | tappable word chips fill the focused blank (typing also allowed) |
| mixed groups (6) | sub-tasks rendered sequentially in the same questions card |

## Build / sign

Requires Xcode 16.4 (16.2's iOS 18.2 SDK has no matching simulator runtime
on the macos-15 runner, which breaks the build). The project has no
`Assets.xcassets` / app icon — asset catalogs broke cloud builds before.

Local build (unsigned):

```sh
xcodebuild -project IELTSAtlasApp.xcodeproj -scheme IELTSAtlasApp \
  -configuration Release -sdk iphoneos -destination "generic/platform=iOS" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO build
```

Cloud build: push to GitHub; the workflow in
`.github/workflows/ios-unsigned-ipa.yml` downloads the official ZIP, verifies
its SHA-256, regenerates `Exams.json` + `Media`, builds unsigned, and uploads
the `unsigned-ipa` artifact. Sign the `.ipa` yourself (AltStore / SideStore /
TrollStore / personal developer certificate) — it will not install unsigned.

## Credit and licence

Data: [sallowayma-git/IELTS-practice](https://github.com/sallowayma-git/IELTS-practice),
v0.6.3.2, GPL-3.0. This app is for **personal use only** — do not publicly
redistribute the bundled exam data.
