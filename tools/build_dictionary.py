#!/usr/bin/env python3
"""Build a compact English-English dictionary for the IELTS Atlas app.

Takes a full dictionary dataset (JSONL, one entry per line, from
CloudBytes-Academy/English-Dictionary-Open-Source v2 — public-domain
Webster's 1913 + Open English WordNet 2025+) and the app's Exams.json,
and writes IELTSAtlasApp/Dictionary.json containing ONLY the words that
appear in the exam data, so long-press lookup works offline.

Usage:
    python3 tools/build_dictionary.py [dictionary.jsonl] [Exams.json] [Dictionary.json]

Defaults (relative to the repo root, i.e. the directory containing this
file's parent):
    dictionary.jsonl -> <repo>/tools/dictionary.jsonl  (or pass a path)
    Exams.json       -> <repo>/IELTSAtlasApp/Exams.json
    Dictionary.json  -> <repo>/IELTSAtlasApp/Dictionary.json

Output shape (compact JSON, keys sorted, lowercase words):
    {"abandon": [{"pos": "verb", "def": "To give up..."}, ...], ...}

Rules:
- Exam vocabulary: every word in passage text (title, subtitle, intro,
  paragraphs), question stems, statements, options (text, plus word-like
  ids for word-bank pools), instructions, headings, and completion
  content text (text segments, table headers, flow-chart titles/headings).
  Words are lowercased, split on internal hyphens/apostrophes, and kept
  only if they are letters a-z of length >= 2. Explanations (Chinese) and
  answer keys are NOT included.
- Per word: at most 4 definitions, preferring real definitions over
  Webster's cross-reference pointers ("of Study", "See ...") and then
  shorter ones, with at least one definition per part of speech where
  available (shortest per POS first, then the remaining shortest).
  Identical definitions are deduped. "pos" comes from the source `pos`
  field, falling back to `wordtype` (trailing "." stripped), else "".
- Stem fallback: an exam word with no exact entry — or whose exact entry
  is only cross-references — is looked up by stripping a common suffix
  (ies->y, es/s, ing, ed, ly, er/est), only when the stem itself is in
  the dictionary. The stem's definitions are stored under the exam word,
  so the app only ever does an exact lookup.
- Deterministic output: keys sorted, compact separators, UTF-8.
"""

import json
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent

WORD_RE = re.compile(r"[a-z]+")

# Suffix-stripping rules for the stem fallback: (suffix, replacement).
# Tried in order; the first stem found in the dictionary wins.
STEM_RULES = [
    ("ies", "y"),    # studies -> study
    ("ing", "e"),    # making -> make
    ("ing", ""),     # running -> runn (then 'run' via double-letter rule below)
    ("ed", "e"),     # baked -> bake
    ("ed", ""),      # walked -> walk
    ("es", ""),      # watches -> watch
    ("er", ""),      # faster -> fast (also: teacher -> teach, not in dict)
    ("est", ""),     # fastest -> fast
    ("ly", ""),      # quickly -> quick
    ("s", ""),       # cats -> cat
]


def extract_exam_words(exams_path: Path) -> set:
    """Collect the deduplicated lowercase vocabulary of the exam data."""
    data = json.loads(exams_path.read_text(encoding="utf-8"))
    words: set = set()

    def add_text(text):
        if not text:
            return
        text = text.lower()
        # Split on hyphens/apostrophes by simply taking letter runs.
        for w in WORD_RE.findall(text):
            if len(w) >= 2:
                words.add(w)

    def add_option(opt):
        if not opt:
            return
        add_text(opt.get("text"))
        # Word-bank pools sometimes key options by the word itself
        # (id == the word, e.g. "logical"); bare letters/roman numerals
        # are harmless (they just never match a definition).
        oid = opt.get("id")
        if oid and len(oid) >= 2 and oid.isalpha():
            words.add(oid.lower())

    def walk_group(group):
        add_text(group.get("heading"))
        add_text(group.get("instruction"))
        add_text(group.get("stem"))
        for item in group.get("items") or []:
            add_text(item.get("stem"))
            add_text(item.get("statement"))
            for opt in item.get("options") or []:
                add_option(opt)
        for opt in group.get("options") or []:
            add_option(opt)
        content = group.get("content")
        if content:
            kind = content.get("kind")
            if kind == "text":
                for block in content.get("blocks") or []:
                    add_text(block.get("heading"))
                    for seg in block.get("segments") or []:
                        if seg.get("type") == "text":
                            add_text(seg.get("text"))
            elif kind == "table":
                for h in content.get("headers") or []:
                    add_text(h)
                for row in content.get("rows") or []:
                    for cell in row:
                        for seg in cell.get("segments") or []:
                            if seg.get("type") == "text":
                                add_text(seg.get("text"))
            elif kind == "flow-chart":
                add_text(content.get("title"))
                for step in content.get("steps") or []:
                    add_text(step.get("heading"))
                    for block in step.get("blocks") or []:
                        add_text(block.get("heading"))
                        for seg in block.get("segments") or []:
                            if seg.get("type") == "text":
                                add_text(seg.get("text"))
        image = group.get("image")
        if image:
            add_text(image.get("alt"))
        for sub in group.get("subGroups") or []:
            walk_group(sub)

    for exam in data["exams"]:
        add_text(exam.get("title"))
        passage = exam.get("passage") or {}
        add_text(passage.get("title"))
        add_text(passage.get("subtitle"))
        add_text(passage.get("intro"))
        for para in passage.get("paragraphs") or []:
            add_text(para.get("text"))
        for group in exam.get("groups") or []:
            walk_group(group)

    return words


def load_dictionary(dict_path: Path) -> dict:
    """Load the JSONL dictionary into {lowercase word: [(pos, def)]}.

    Skips multi-word headwords (the app looks up single words), entries
    with no definition, and headwords containing non-letters.
    """
    entries: dict = {}
    with dict_path.open(encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                continue
            word = (obj.get("word") or "").lower().strip()
            definition = (obj.get("definition") or "").strip()
            if not word or not definition:
                continue
            if not WORD_RE.fullmatch(word):
                continue  # phrases, contractions, hyphenated forms, etc.
            pos = obj.get("pos") or ""
            if not pos:
                wt = (obj.get("wordtype") or "").strip().rstrip(".")
                pos = wt
            entries.setdefault(word, []).append((pos, definition))
    return entries


def is_crossref(definition: str) -> bool:
    """True for Webster's pointer entries ("of Study", "See ...",
    "Plural of ...") — not a real definition, just a pointer to another
    headword. These are deprioritised, and an exam word whose exact entry
    is only pointers falls back to its stem instead."""
    return bool(re.match(
        r"^(of|see|plural of|pl\.? of|past tense of|past participle of)\b",
        definition.strip(), re.IGNORECASE))


def pick_definitions(defs, limit=4):
    """Dedupe and keep at most `limit` definitions, preferring real
    definitions over cross-references, then shorter ones, with at least
    one definition per part of speech where available."""
    seen = set()
    uniq = []
    for pos, definition in defs:
        key = (pos, definition)
        if key in seen:
            continue
        seen.add(key)
        uniq.append((pos, definition))
    # Real definitions first, cross-references last; then shortest.
    ranked = sorted(uniq, key=lambda pd: (is_crossref(pd[1]), len(pd[1])))
    # Shortest per POS first (POS diversity), then the rest in ranked order.
    by_pos: dict = {}
    for pos, definition in ranked:
        if pos not in by_pos:
            by_pos[pos] = definition
    chosen = [(pos, d) for pos, d in sorted(
        by_pos.items(), key=lambda kv: (is_crossref(kv[1]), len(kv[1])))]
    chosen = chosen[:limit]
    chosen_defs = {d for _, d in chosen}
    for pos, definition in ranked:
        if len(chosen) >= limit:
            break
        if definition not in chosen_defs:
            chosen.append((pos, definition))
    return [{"pos": pos, "def": definition} for pos, definition in chosen]


def stem_fallback(word: str, entries: dict):
    """Try common suffix-stripped stems; return the stem that is in the
    dictionary, or None. Also handles doubled consonants (running->run)."""
    for suffix, repl in STEM_RULES:
        if not word.endswith(suffix) or len(word) <= len(suffix) + 1:
            continue
        stem = word[: -len(suffix)] + repl
        if stem in entries:
            return stem
        # Doubled final consonant: running -> runn -> run
        if len(stem) >= 3 and stem[-1] == stem[-2] and stem[:-1] in entries:
            return stem[:-1]
    return None


def build(dict_path: Path, exams_path: Path, out_path: Path):
    vocab = extract_exam_words(exams_path)
    entries = load_dictionary(dict_path)

    result = {}
    covered_exact = 0
    covered_stem = 0
    missing = []
    for word in sorted(vocab):
        defs = entries.get(word)
        # An exact entry that is only cross-references ("of Study") is no
        # better than no entry: prefer the stem's real definitions.
        if defs and not all(is_crossref(d) for _, d in defs):
            result[word] = pick_definitions(defs)
            covered_exact += 1
            continue
        stem = stem_fallback(word, entries)
        if stem:
            result[word] = pick_definitions(entries[stem])
            covered_stem += 1
            continue
        if defs:
            # Only cross-reference definitions and no stem: keep them
            # (better than nothing).
            result[word] = pick_definitions(defs)
            covered_exact += 1
            continue
        missing.append(word)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, sort_keys=True,
                  separators=(",", ":"))
        f.write("\n")

    return {
        "vocab_total": len(vocab),
        "covered_exact": covered_exact,
        "covered_stem": covered_stem,
        "covered_total": covered_exact + covered_stem,
        "missing": missing,
        "missing_count": len(missing),
        "out_size": out_path.stat().st_size,
        "out_words": len(result),
    }


def main(argv):
    dict_path = Path(argv[1]) if len(argv) > 1 else REPO / "tools" / "dictionary.jsonl"
    exams_path = Path(argv[2]) if len(argv) > 2 else REPO / "IELTSAtlasApp" / "Exams.json"
    out_path = Path(argv[3]) if len(argv) > 3 else REPO / "IELTSAtlasApp" / "Dictionary.json"
    stats = build(dict_path, exams_path, out_path)
    total = stats["vocab_total"]
    cov = stats["covered_total"]
    print(f"exam vocabulary: {total} unique words")
    print(f"covered (exact): {stats['covered_exact']}")
    print(f"covered (stem fallback): {stats['covered_stem']}")
    print(f"covered total: {cov} ({100.0 * cov / total:.1f}%)")
    print(f"missing: {stats['missing_count']} ({100.0 * stats['missing_count'] / total:.1f}%)")
    print(f"wrote {out_path} ({stats['out_size']:,} bytes, {stats['out_words']:,} words)")
    if stats["missing"]:
        print("missing sample:", ", ".join(stats["missing"][:40]))


if __name__ == "__main__":
    main(sys.argv)
