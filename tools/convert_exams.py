#!/usr/bin/env python3
"""Convert upstream IELTS-practice reading exams (v0.6.3.2) to clean JSON.

Reads /tmp/ielts-zip (read-only) + manifest.js + reading-explanations, and emits
IELTSAtlasApp/Exams.json (Codable-friendly) plus IELTSAtlasApp/Media/ diagrams.

Usage (paths relative to the repo root, ~/workspace/ielts-atlas-app-v3/):
    python3 tools/convert_exams.py --zip-dir /tmp/ielts-zip \
        --out IELTSAtlasApp/Exams.json --media-dir IELTSAtlasApp/Media

Deterministic and idempotent: no timestamps in the output; JSON is written with
sorted keys. Exits non-zero if coverage is incomplete, unless a gap is explicitly
whitelisted in WHITELISTED_GAPS below with a reason.

Stdlib only (ffmpeg is used, if present, to convert the one AVIF diagram to PNG).
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
from html.parser import HTMLParser
from pathlib import Path

# ---------------------------------------------------------------------------
# Known gaps that do NOT fail the run (each with a reason). Anything else
# incomplete fails with a non-zero exit.
# ---------------------------------------------------------------------------
WHITELISTED_GAPS = {
    # p3-low-240 has no explanation file upstream (238/239 files exist).
    "missing_explanation_file": {"p3-low-240": "no explanation file upstream"},
    # 21 exams have zero explanation sections upstream; 354/3209 questions have
    # no explanation item; 14 exams have empty passageNotes. Expected gaps:
    # counted in the report, never fatal.
    "explanation_coverage": "upstream gaps; counted per exam in the report",
    # The verified data bug fixed by this converter (see fix_answer_key()).
    "answer_key_fix": {"p1-low-34:q11": "'4/four' is unanswerable upstream; split to ['4','four']"},
}

EXPECTED_EXAMS = 239
EXPECTED_GROUPS = 660
EXPECTED_QUESTIONS = 3209

ROMAN_RE = re.compile(r"^[ivxlcdm]+$")
LETTER_RE = re.compile(r"^[a-z]$", re.IGNORECASE)

# ---------------------------------------------------------------------------
# Minimal tolerant DOM (html.parser based; upstream HTML has stray tags)
# ---------------------------------------------------------------------------
VOID_TAGS = {"input", "br", "img", "hr", "meta", "link", "col", "area", "base"}


class Node:
    __slots__ = ("tag", "attrs", "children", "parent")

    def __init__(self, tag, attrs, parent=None):
        self.tag = tag
        self.attrs = attrs
        self.children = []  # Node | str
        self.parent = parent

    def __repr__(self):
        return f"<{self.tag} {self.attrs}>"


class _Parser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = Node("root", {})
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = Node(tag, dict(attrs), parent=self.stack[-1])
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        node = Node(tag, dict(attrs), parent=self.stack[-1])
        self.stack[-1].children.append(node)

    def handle_endtag(self, tag):
        # Pop until the matching open tag; ignore unmatched closers (stray
        # </section> etc. in upstream HTML).
        for i in range(len(self.stack) - 1, 0, -1):
            if self.stack[i].tag == tag:
                del self.stack[i:]
                return

    def handle_data(self, data):
        if data:
            self.stack[-1].children.append(data)


def parse_html(html):
    p = _Parser()
    p.feed(html or "")
    p.close()
    return p.root


def classes(node):
    return (node.attrs.get("class") or "").split()


def has_class(node, name):
    return name in classes(node)


def has_any_class(node, names):
    return any(c in classes(node) for c in names)


def iter_elements(node):
    """Yield element nodes in document order (pre-order DFS)."""
    for child in node.children:
        if isinstance(child, Node):
            yield child
            yield from iter_elements(child)


def find_all(node, tag=None, pred=None):
    out = []
    for el in iter_elements(node):
        if tag is not None and el.tag != tag:
            continue
        if pred is not None and not pred(el):
            continue
        out.append(el)
    return out


def find_first(node, tag=None, pred=None):
    for el in iter_elements(node):
        if tag is not None and el.tag != tag:
            continue
        if pred is not None and not pred(el):
            continue
        return el
    return None


def text_of(node):
    """Plain text of a node: all descendant strings joined, whitespace collapsed."""
    if isinstance(node, str):
        return collapse(node)
    parts = []
    for child in node.children:
        if isinstance(child, str):
            parts.append(child)
        else:
            parts.append(text_of(child))
    return collapse(" ".join(parts))


def collapse(s):
    return re.sub(r"\s+", " ", s or "").strip()


def raw_text_of(node):
    """Text without collapsing (used for segment building)."""
    if isinstance(node, str):
        return node
    return "".join(raw_text_of(c) for c in node.children)


# ---------------------------------------------------------------------------
# JS payload extraction (manifest / exam files / explanation files are all
# JS wrappers around strict JSON)
# ---------------------------------------------------------------------------
def load_js_payload(path, marker):
    s = Path(path).read_text(encoding="utf-8")
    i = s.index(marker)
    j = s.index("{", i)
    depth = 0
    k = j
    in_str = False
    esc = False
    while k < len(s):
        c = s[k]
        if in_str:
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
        else:
            if c == '"':
                in_str = True
            elif c == "{":
                depth += 1
            elif c == "}":
                depth -= 1
                if depth == 0:
                    return json.loads(s[j:k + 1])
        k += 1
    raise ValueError(f"unbalanced braces in {path}")


# ---------------------------------------------------------------------------
# Word-limit hints (instruction text only; upstream never enforces them)
# ---------------------------------------------------------------------------
_WORDS = {"one": 1, "two": 2, "three": 3}
_WORD_LIMIT_RES = [
    # "Choose ONE WORD ONLY ..." / "Choose NO MORE THAN TWO WORDS (AND/OR A NUMBER) ..."
    re.compile(
        r"(choose\s+)?(one word only|no more than (one|two|three) words"
        r"(\s+and\s*/\s*or\s+a number)?|one word\s+and\s*/\s*or\s+a number)",
        re.IGNORECASE,
    ),
    # "Write ONE YEAR from the text ..." / "Write NO MORE THAN TWO WORDS ..."
    re.compile(
        r"write\s+(one year|one word only|no more than (one|two|three) words"
        r"(\s+and\s*/\s*or\s+a number)?)",
        re.IGNORECASE,
    ),
    # "Each blank can be filled with a maximum of 3 words."
    re.compile(r"maximum of (\d+) words", re.IGNORECASE),
    # Bare phrase without "Choose" (e.g. "ONE WORD ONLY from the passage ...").
    re.compile(
        r"\b(one word only|no more than (one|two|three) words"
        r"(\s+and\s*/\s*or\s+a number)?|one word\s+and\s*/\s*or\s+a number)\b",
        re.IGNORECASE,
    ),
]


def parse_word_limit(text):
    """Return {raw, maxWords, allowsNumber} or None."""
    if not text:
        return None
    t = collapse(text)
    for rx in _WORD_LIMIT_RES:
        m = rx.search(t)
        if not m:
            continue
        raw = collapse(m.group(0))
        low = raw.lower()
        if "maximum of" in low:
            return {"raw": raw, "maxWords": int(m.group(1)), "allowsNumber": False}
        if "one year" in low:
            return {"raw": raw, "maxWords": 1, "allowsNumber": False}
        num = None
        for w, n in _WORDS.items():
            if re.search(rf"\b{w}\b", low):
                num = n
                break
        if "one word only" in low:
            num = 1
        if num is None:
            continue
        return {
            "raw": raw,
            "maxWords": num,
            "allowsNumber": "number" in low,
        }
    return None


# ---------------------------------------------------------------------------
# Answer-key normalisation
# ---------------------------------------------------------------------------
def fix_answer_key(exam_id, qid, value, group_type):
    """Trim; uppercase single letters (except roman-numeral heading keys);
    keep arrays as-is. Applies the verified p1-low-34 data-bug fix."""
    if exam_id == "p1-low-34" and qid == "q11":
        assert value == "4/four", f"p1-low-34 q11 key changed upstream: {value!r}"
        return ["4", "four"]
    if isinstance(value, list):
        return [v.strip() if isinstance(v, str) else v for v in value]
    v = value.strip() if isinstance(value, str) else value
    if (
        isinstance(v, str)
        and len(v) == 1
        and v.isalpha()
        and group_type != "heading-matching"
    ):
        return v.upper()
    return v


# ---------------------------------------------------------------------------
# Text helpers
# ---------------------------------------------------------------------------
_LEADING_NUM_RE = re.compile(r"^\d{1,2}[.\)]?\s+")
_LEADING_NUM_PAREN_RE = re.compile(r"^\(\d{1,2}\)\s+")


def strip_leading_number(s):
    """Strip one leading display number ('27 ', '27. ', '(27) ') from a stem."""
    s = collapse(s)
    s = _LEADING_NUM_RE.sub("", s, count=1)
    s = _LEADING_NUM_PAREN_RE.sub("", s, count=1)
    return s


def strip_leading_label(s, label):
    """Strip a leading option label ('A ', 'A. ', 'iv. ') from option text."""
    s = collapse(s)
    if not label:
        return s
    pat = re.compile(r"^" + re.escape(label) + r"[.\)]?\s+", re.IGNORECASE)
    return pat.sub("", s, count=1)


def strip_any_leading_label(s):
    """Strip one leading label-like token (single letter or roman numeral)."""
    s = collapse(s)
    m = re.match(r"^([A-Za-z]{1,4})[.\)]\s+(.*)$", s)
    if m and (len(m.group(1)) == 1 or ROMAN_RE.match(m.group(1).lower())):
        return m.group(2)
    m = re.match(r"^([A-Za-z])\s+(.*)$", s)
    if m:
        return m.group(2)
    return s

# ---------------------------------------------------------------------------
# Segment walker: turns an element's children into text/blank segments.
# A blank is a text <input name="qN"> or a drop-target span
# (class drop-target-summary / drop-target-completion / match-dropzone with
# data-question). A preceding <strong>NN</strong> is the display number.
# ---------------------------------------------------------------------------
def segments_of(node, display_map, include_lists=False):
    """Return a list of {"type":"text","text":...} /
    {"type":"blank","questionId":...,"displayNumber":...} segments.
    Nested <ul>/<ol> are skipped unless include_lists=True (table cells and
    flow-chart boxes embed their blanks in lists)."""
    segments = []
    buf = []  # pending raw text pieces

    def flush_text():
        if not buf:
            return
        txt = collapse("".join(buf))
        buf.clear()
        if txt:
            if segments and segments[-1]["type"] == "text" and segments[-1]["text"] != "\n":
                segments[-1]["text"] = collapse(segments[-1]["text"] + " " + txt)
            else:
                segments.append({"type": "text", "text": txt})

    def add_blank(qid):
        flush_text()
        segments.append(
            {
                "type": "blank",
                "questionId": qid,
                "displayNumber": display_map.get(qid),
            }
        )

    children = list(node.children) if isinstance(node, Node) else [node]
    i = 0
    while i < len(children):
        child = children[i]
        if isinstance(child, str):
            buf.append(child)
            i += 1
            continue
        tag = child.tag
        if tag in ("ul", "ol"):
            # Nested lists are separate blocks (handled by the caller); their
            # text/blanks must not leak into the enclosing segment — unless
            # include_lists (table cells / flow-chart boxes embed blanks in
            # lists, where the list IS the content).
            if include_lists:
                for li in [c for c in child.children if isinstance(c, Node) and c.tag == "li"]:
                    if buf:
                        buf.append(" ")
                    for s in segments_of(li, display_map, include_lists=True):
                        if s["type"] == "text" and s["text"] == "\n":
                            flush_text()
                            segments.append(s)
                        elif s["type"] == "text":
                            buf.append(s["text"])
                        else:
                            add_blank(s["questionId"])
            i += 1
            continue
        if tag in ("div", "span", "li", "p", "em", "i", "b", "u", "small", "sub", "sup",
                  "label", "h1", "h2", "h3", "h4", "h5", "h6"):
            # Container element: walk its children in place, except that
            # drop-target / dropzone spans and question-number spans are
            # handled below. (Summary word-banks use .drop-target-summary
            # spans; some 18-exam-style summaries use plain .dropzone /
            # .match-dropzone spans with data-question instead.)
            if tag == "span" and has_any_class(
                child, ("drop-target-summary", "drop-target-completion", "dropzone", "match-dropzone")
            ):
                qid = child.attrs.get("data-question") or ""
                if re.fullmatch(r"q\d+", qid):
                    add_blank(qid)
                i += 1
                continue
            if tag == "span" and has_class(child, "question-number"):
                i += 1
                continue
            sub = segments_of(child, display_map, include_lists)
            # Splice the sub-segments in, merging adjacent text.
            for s in sub:
                if s["type"] == "text" and s["text"] == "\n":
                    flush_text()
                    segments.append(s)
                elif s["type"] == "text":
                    buf.append(s["text"])
                else:
                    add_blank(s["questionId"])
            i += 1
            continue
        if tag == "br":
            flush_text()
            segments.append({"type": "text", "text": "\n"})
            i += 1
            continue
        if tag == "input" and (child.attrs.get("type") or "text") == "text":
            name = child.attrs.get("name") or ""
            if re.fullmatch(r"q\d+", name):
                add_blank(name)
            i += 1
            continue
        if tag == "a":
            # Anchor markers (<a id="qN-anchor">) carry no content.
            i += 1
            continue
        if tag == "strong":
            # A bare number strong immediately before a blank is the display
            # number for that blank; otherwise it is emphasised text.
            txt = collapse(raw_text_of(child))
            nxt = None
            for j in range(i + 1, len(children)):
                c = children[j]
                if isinstance(c, str):
                    if c.strip():
                        break
                    continue
                nxt = c
                break
            is_num = re.fullmatch(r"\d{1,2}", txt or "") is not None
            is_blank_next = (
                nxt is not None
                and (
                    (nxt.tag == "input" and (nxt.attrs.get("type") or "text") == "text")
                    or (
                        nxt.tag == "span"
                        and has_any_class(
                            nxt, ("drop-target-summary", "drop-target-completion", "dropzone", "match-dropzone")
                        )
                    )
                )
            )
            if is_num and is_blank_next:
                # Display number is recorded on the blank via display_map;
                # nothing to emit.
                i += 1
                continue
            buf.append(raw_text_of(child))
            i += 1
            continue
        # Any other element: recurse into its text (strong/em/i/span/...).
        buf.append(raw_text_of(child))
        i += 1
    flush_text()
    # Drop a trailing bare "\n" segment.
    while segments and segments[-1] == {"type": "text", "text": "\n"}:
        segments.pop()
    return segments


def segments_have_blank(segments):
    return any(s["type"] == "blank" for s in segments)


def blanks_in_segments(segments):
    return [s["questionId"] for s in segments if s["type"] == "blank"]


# ---------------------------------------------------------------------------
# Instruction / heading extraction for one task chunk
# ---------------------------------------------------------------------------
OPTION_LIST_CLASSES = {
    "sentence-ending-options",
    "classification-options",
    "headings-list",
    "word-list",
}

WIDGET_CLASSES = {
    "question-item",
    "match-question-item",
    "q-match-item",
    "completion-item",
    "match-row",
    "summary-text",
    "summary-completion",
    "notes-completion",
    "options-pool",
    "option-pool",
    "headings-pool",
    "cardpool",
    "word-list",
    "list-box",
    "diagram-container",
    "diagram-inputs",
    "flowchart",
    "flow-chart",
}


def _child_has_widget(node):
    if not isinstance(node, Node):
        return False
    if node.tag in ("input", "select", "table"):
        return True
    if node.tag == "span" and has_any_class(
        node, ("drop-target-summary", "drop-target-completion", "match-dropzone", "dropzone")
    ):
        return True
    if node.tag == "div" and has_any_class(node, WIDGET_CLASSES):
        return True
    if node.tag in ("ul", "ol") and any(
        isinstance(c, Node) and c.tag == "li" and find_first(c, tag="input")
        for c in node.children
    ):
        return True
    return any(_child_has_widget(c) for c in node.children if isinstance(c, Node))


def extract_heading_and_instruction(chunk):
    """Return (heading, instruction). heading = 'Questions X–Y' text or None;
    instruction = leading <p>/legend text before the first widget, with
    paper answer-sheet directions stripped."""
    heading = None
    instr_parts = []
    for child in chunk.children:
        if not isinstance(child, Node):
            continue
        if child.tag in ("h3", "h4"):
            t = text_of(child)
            if t.lower().startswith("question"):
                heading = t
            elif t:
                # Some groups put the instruction in an <h4> ("Complete the
                # notes below.") instead of a <p>.
                instr_parts.append(t)
            continue
        if _child_has_widget(child):
            break
        if child.tag == "p":
            t = text_of(child)
            if t:
                instr_parts.append(t)
        elif child.tag in ("ul", "ol") and not has_any_class(child, OPTION_LIST_CLASSES):
            t = text_of(child)
            if t:
                instr_parts.append(t)
    instruction = collapse(" ".join(instr_parts))
    # Strip paper answer-sheet directions ("Write your answers in boxes ...").
    instruction = re.sub(
        r"Write your answers in boxes [^.]*\.?",
        "",
        instruction,
        flags=re.IGNORECASE,
    )
    instruction = re.sub(
        r"Write the correct (letter|number)[^.]*on your answer sheet\.?",
        "",
        instruction,
        flags=re.IGNORECASE,
    )
    instruction = re.sub(
        r"In boxes [^.]*on your answer sheet[^.]*\.?",
        "",
        instruction,
        flags=re.IGNORECASE,
    )
    return heading, collapse(instruction)


def parse_display_numbers_from_heading(heading):
    """'Questions 27–31' -> [27..31]; 'Questions 14 and 15' -> [14,15]."""
    if not heading:
        return []
    nums = [int(n) for n in re.findall(r"\d+", heading)]
    if len(nums) >= 2 and ("–" in heading or "-" in heading or "—" in heading):
        return list(range(nums[0], nums[1] + 1))
    return nums


def expand_display_value(value):
    """'38-40' -> {38,39,40}; '27' -> {27}."""
    m = re.fullmatch(r"(\d+)\s*[-–]\s*(\d+)", (value or "").strip())
    if m:
        return set(range(int(m.group(1)), int(m.group(2)) + 1))
    if re.fullmatch(r"\d+", (value or "").strip()):
        return {int(value)}
    return set()


# ---------------------------------------------------------------------------
# Classification: kind is a widget label, not the IELTS type. Derive the true
# type from instruction text + widget + answer shape (Appendix A matrix).
# ---------------------------------------------------------------------------
def _normalise_radio_value(v):
    """Canonicalise a radio/select value for TFNG/YNNG detection. Full words
    map to TRUE/FALSE/YES/NO/NOT GIVEN; bare letters are left alone here —
    the set-level check in radio_choice_set() decides whether T/F/NG etc.
    are booleans or option letters."""
    v = (v or "").strip().upper()
    return {
        "TRUE": "TRUE",
        "FALSE": "FALSE",
        "NOT GIVEN": "NOT GIVEN",
        "NOTGIVEN": "NOT GIVEN",
        "NOT-GIVEN": "NOT GIVEN",
        "YES": "YES",
        "NO": "NO",
    }.get(v, v)


def radio_choice_set(chunk):
    """If the chunk's radios/selects are all TFNG or all YNNG values, return
    'TFNG' / 'YNNG'; else None. Single letters only count as booleans when
    the whole set is {T,F,NG} or {Y,N,NG} — a bare 'F' among A–H is the
    option letter F, not FALSE."""
    vals = set()
    for inp in find_all(chunk, tag="input"):
        if (inp.attrs.get("type") or "").lower() == "radio":
            vals.add(_normalise_radio_value(inp.attrs.get("value")))
    for sel in find_all(chunk, tag="select"):
        for opt in find_all(sel, tag="option"):
            v = (opt.attrs.get("value") or "").strip()
            if v:
                vals.add(_normalise_radio_value(v))
    if vals and vals <= {"TRUE", "FALSE", "NOT GIVEN"}:
        return "TFNG"
    if vals and vals <= {"YES", "NO", "NOT GIVEN"}:
        return "YNNG"
    if vals and vals <= {"T", "F", "NG"}:
        return "TFNG"
    if vals and vals <= {"Y", "N", "NG"}:
        return "YNNG"
    if vals and vals <= {"T", "F", "NOT GIVEN"}:
        return "TFNG"
    if vals and vals <= {"Y", "N", "NOT GIVEN"}:
        return "YNNG"
    return None


def has_checkboxes(chunk):
    return any(
        (i.attrs.get("type") or "").lower() == "checkbox"
        for i in find_all(chunk, tag="input")
    )


def classify(chunk, kind, instruction, answer_key, qids):
    """Return the derived true IELTS type string, or 'unknown'."""
    t = (instruction or "").lower()
    # 1. TFNG vs YNNG is decided by the radio/select values, never by kind.
    cs = radio_choice_set(chunk)
    if cs == "TFNG":
        return "true-false-not-given"
    if cs == "YNNG":
        return "yes-no-not-given"
    # 2. Instruction phrases (order matters: specific before general).
    if "choose the correct heading for" in t:
        return "heading-matching"
    if "which paragraph contains the following information" in t:
        return "matching-information"
    if "which section contains the following information" in t:
        return "matching-information"
    if "complete each sentence with the correct ending" in t:
        return "matching-sentence-endings"
    if "classify the following" in t:
        return "classification"
    if "match each date with the correct event" in t:
        return "matching-features"
    if "match each technique with the correct use" in t:
        return "matching-features"
    if "match each" in t or "match the following" in t:
        return "matching-features"
    if "complete the summary" in t:
        return "summary-completion"
    if "complete the notes" in t:
        return "note-completion"
    if "complete the table" in t:
        return "table-completion"
    if "complete the flow-chart" in t or "complete the flow chart" in t:
        return "flow-chart"
    if "label the diagram" in t or "complete the diagram" in t:
        return "diagram-labelling"
    if "complete the sentences" in t:
        return "sentence-completion"
    if "answer the questions below" in t:
        return "short-answer"
    # 3. Structural fallbacks (groups whose instruction is only a word-limit
    # line, e.g. p1-low-53's flow-chart, or notes groups with no <p> at all).
    if find_first(chunk, tag="div", pred=lambda d: has_any_class(d, ("notes-completion", "kelman-notes"))):
        return "note-completion"
    if find_first(chunk, tag="div", pred=lambda d: has_any_class(d, ("summary-text", "summary-completion"))):
        return "summary-completion"
    if find_first(chunk, tag="table", pred=lambda tb: find_first(tb, tag="input", pred=lambda i: (i.attrs.get("type") or "text") == "text")):
        return "table-completion"
    if find_all(
        chunk, tag="div", pred=lambda d: has_any_class(d, ("flowchart-box", "flow-box", "flow-item", "flowchart-item", "flow-node", "step", "flow-chart-box"))
    ):
        return "flow-chart"
    if find_first(chunk, tag="img") is not None:
        return "diagram-labelling"
    # 3. Widget / structure fallbacks.
    if has_checkboxes(chunk):
        return "multiple-choice-choose-2-3"
    if "choose two" in t or "choose three" in t:
        return "multiple-choice-choose-2-3"
    if (
        "choose the correct letter" in t
        or "choose the correct answer" in t
        or "choose the option" in t
    ):
        return "multiple-choice-single"
    if find_first(chunk, tag="img") is not None:
        return "diagram-labelling"
    if find_all(
        chunk, tag="div", pred=lambda d: has_any_class(d, ("flowchart-box", "flow-box", "flow-item", "flowchart-item", "flow-node"))
    ):
        return "flow-chart"
    if "agree with the views" in t or "agree with the claims of the writer" in t:
        return "yes-no-not-given"
    if "agree with the information" in t:
        return "true-false-not-given"
    # Bare question stems with text inputs (e.g. p1-low-116, p3-high-164).
    if find_all(chunk, tag="input", pred=lambda i: (i.attrs.get("type") or "text") == "text"):
        stems = [
            text_of(p)
            for p in find_all(chunk, tag="p")
            if text_of(p).rstrip().endswith("?")
        ]
        if stems:
            return "short-answer"
    if kind == "notes_completion":
        return "note-completion"
    return "unknown"


# ---------------------------------------------------------------------------
# Options (the pool a question is answered from)
# ---------------------------------------------------------------------------
def _option_from_element(el, id_attr, text):
    """Build {id,label,text} from a pool element. id_attr is the data-*
    attribute value; text is the element's plain text."""
    oid = (el.attrs.get(id_attr) or "").strip()
    txt = collapse(text)
    if not oid:
        return None
    # Leading label token in the text (letter / roman numeral).
    label = None
    m = re.match(r"^([A-Za-z]{1,4})[.\)]?\s+", txt)
    if m and (len(m.group(1)) == 1 or ROMAN_RE.match(m.group(1).lower())):
        label = m.group(1)
        txt = collapse(txt[m.end():])
    elif re.match(r"^[A-Za-z]\s+", txt):
        label = txt.split(None, 1)[0]
        txt = collapse(txt[len(label):])
    if label is None:
        label = oid
    # For word banks the id is the word itself; the leading letter is the label.
    if oid.lower() != (label or "").lower() and len(oid) > 1 and not ROMAN_RE.match(oid.lower()):
        # oid is a word (e.g. data-word="marketing team"); text is the word.
        txt = oid if not txt else txt
    return {"id": oid, "label": label, "text": txt if txt else None}


def _pool_option(el):
    """Build {id,label,text} from a pool element, trying each data-* id
    attribute in turn (data-option / data-heading / data-value / data-word /
    data-key — upstream uses all five)."""
    for attr in ("data-option", "data-heading", "data-value", "data-word", "data-key"):
        if attr in el.attrs:
            return _option_from_element(el, attr, text_of(el))
    return None


def _options_from_ul(ul):
    """Options from a <ul> whose <li>s start with a letter, either as
    <strong>A</strong> text or as plain 'A text' / 'A. text'."""
    opts = []
    for li in [c for c in ul.children if isinstance(c, Node) and c.tag == "li"]:
        letter = (li.attrs.get("data-letter") or "").strip()
        txt = text_of(li)
        if not letter:
            strong = find_first(li, tag="strong")
            if strong is not None:
                cand = collapse(raw_text_of(strong))
                if re.fullmatch(r"[A-Za-z]", cand or ""):
                    letter = cand
                    txt = strip_leading_label(txt, letter)
        if not letter:
            m = re.match(r"^([A-Za-z])[.\)]?\s+(.+)$", txt)
            if m:
                letter, txt = m.group(1), m.group(2)
        if letter:
            opts.append({"id": letter, "label": letter, "text": collapse(txt) or None})
    return opts


def extract_pool_options(chunk):
    """Extract a shared option pool, trying every upstream encoding in order.
    Returns a list of {id,label,text} or []."""
    # 1. Headings pool (drag-items with data-heading).
    pool = find_first(chunk, tag="div", pred=lambda d: has_class(d, "headings-pool"))
    if pool is not None:
        opts = []
        for el in find_all(pool, tag="div", pred=lambda d: has_class(d, "drag-item")):
            o = _pool_option(el)
            if o:
                opts.append(o)
        if opts:
            return opts
    # 2. Generic options pool: drag-items / cards / plain <ul> lists.
    for pred in (
        lambda d: has_class(d, "options-pool"),
        lambda d: has_class(d, "option-pool"),
        lambda d: has_class(d, "cardpool"),
    ):
        pool = find_first(chunk, tag="div", pred=pred)
        if pool is None:
            continue
        opts = []
        for el in find_all(pool, tag="div"):
            if not (has_class(el, "drag-item") or has_class(el, "card")):
                continue
            o = _pool_option(el)
            if o:
                opts.append(o)
        if opts:
            return opts
        ul = find_first(pool, tag="ul")
        if ul is not None:
            opts = _options_from_ul(ul)
            if opts:
                return opts
    # 3. Word bank (#word-options): .draggable-word / .drag-item.
    bank = find_first(chunk, tag="div", pred=lambda d: d.attrs.get("id") == "word-options")
    if bank is not None:
        opts = []
        for el in find_all(bank, tag="div"):
            if not (has_class(el, "draggable-word") or has_class(el, "drag-item")):
                continue
            o = _pool_option(el)
            if o:
                opts.append(o)
        if opts:
            return opts
    # 4. Static word list: <div class="word-list"> or <div class="options-list">
    # with <span><strong>A</strong> word</span> items, or bare
    # <strong>A</strong> word pairs separated by &nbsp;/ <br>.
    for pred in (lambda d: has_class(d, "word-list"), lambda d: has_class(d, "options-list")):
        wl = find_first(chunk, tag="div", pred=pred)
        if wl is None:
            continue
        opts = []
        for sp in find_all(wl, tag="span"):
            strong = find_first(sp, tag="strong")
            if strong is None:
                continue
            oid = collapse(raw_text_of(strong))
            if not re.fullmatch(r"[A-Za-z]", oid or ""):
                continue
            txt = strip_leading_label(text_of(sp), oid)
            opts.append({"id": oid, "label": oid, "text": txt or None})
        if not opts:
            cur = None
            for c in wl.children:
                if isinstance(c, Node) and c.tag == "strong":
                    oid = collapse(raw_text_of(c))
                    if re.fullmatch(r"[A-Za-z]", oid or ""):
                        cur = {"id": oid, "label": oid, "text": ""}
                        opts.append(cur)
                    else:
                        cur = None
                elif isinstance(c, str) and cur is not None:
                    cur["text"] += c
            for o in opts:
                o["text"] = collapse(o["text"]) or None
        if opts:
            return opts
    # 5. Headings list (ul.headings-list) / classification / list-box <ul>s.
    for cls in ("headings-list", "classification-options"):
        ul = find_first(chunk, tag="ul", pred=lambda u: has_class(u, cls))
        if ul is None:
            continue
        opts = []
        for li in [c for c in ul.children if isinstance(c, Node) and c.tag == "li"]:
            strong = find_first(li, tag="strong")
            if strong is None:
                continue
            oid = collapse(raw_text_of(strong))
            if cls == "headings-list" and not ROMAN_RE.match(oid.lower()):
                continue
            txt = strip_leading_label(text_of(li), oid)
            if oid:
                opts.append({"id": oid, "label": oid, "text": txt or None})
        if opts:
            return opts
    lb = find_first(chunk, tag="div", pred=lambda d: has_class(d, "list-box"))
    if lb is not None:
        opts = []
        for li in find_all(lb, tag="li"):
            strong = find_first(li, tag="strong")
            if strong is None:
                continue
            oid = collapse(raw_text_of(strong))
            txt = strip_leading_label(text_of(li), oid)
            if oid:
                opts.append({"id": oid, "label": oid, "text": txt or None})
        if opts:
            return opts
    # 6. Sentence-ending options <ul> (letters implied by list order A, B, ...).
    ul = find_first(chunk, tag="ul", pred=lambda u: has_class(u, "sentence-ending-options"))
    if ul is not None:
        opts = []
        for idx, li in enumerate(
            [c for c in ul.children if isinstance(c, Node) and c.tag == "li"]
        ):
            letter = chr(ord("A") + idx)
            opts.append({"id": letter, "label": letter, "text": text_of(li) or None})
        if opts:
            return opts
    # 6b. <ul class="options-list"> with <li data-letter="A">text</li>.
    ul = find_first(chunk, tag="ul", pred=lambda u: has_class(u, "options-list"))
    if ul is not None:
        opts = []
        for li in [c for c in ul.children if isinstance(c, Node) and c.tag == "li"]:
            letter = (li.attrs.get("data-letter") or "").strip()
            if letter:
                opts.append({"id": letter, "label": letter, "text": text_of(li) or None})
        if opts:
            return opts
    # 6c. <ul class="question-options-list"> / .sentence-completion-options.
    for pred in (
        lambda u: has_class(u, "question-options-list"),
        lambda u: has_class(u, "sentence-completion-options"),
    ):
        ul = find_first(chunk, tag="ul", pred=pred)
        if ul is None:
            continue
        opts = []
        for li in [c for c in ul.children if isinstance(c, Node) and c.tag == "li"]:
            strong = find_first(li, tag="strong")
            if strong is None:
                continue
            oid = collapse(raw_text_of(strong))
            if not re.fullmatch(r"[A-Za-z]", oid or ""):
                continue
            txt = strip_leading_label(text_of(li), oid)
            opts.append({"id": oid, "label": oid, "text": txt or None})
        if opts:
            return opts
    # 6d. Generic option <ul>: any list whose items start with a single
    # capital letter (in <strong> or as plain 'A text') and which holds no
    # inputs itself (e.g. the class-less classification list in p2-high-141,
    # or the plain endings list in p3-low-999).
    for ul in find_all(chunk, tag="ul"):
        if find_first(ul, tag="input") is not None:
            continue
        opts = _options_from_ul(ul)
        if len(opts) >= 2:
            return opts
    # 7. Matching-table column headers (letters / roman numerals, no text).
    table = find_first(chunk, tag="table", pred=lambda t: has_class(t, "matching-table"))
    if table is not None:
        opts = []
        for th in find_all(table, tag="th"):
            t = collapse(raw_text_of(th))
            if t and (re.fullmatch(r"[A-Z]", t) or ROMAN_RE.match(t.lower())):
                opts.append({"id": t, "label": t, "text": None})
        if opts:
            return opts
    # 8. First <select>'s options (select-style groups).
    sel = find_first(chunk, tag="select")
    if sel is not None:
        opts = []
        for opt in find_all(sel, tag="option"):
            v = (opt.attrs.get("value") or "").strip()
            if v:
                opts.append({"id": v, "label": v, "text": collapse(raw_text_of(opt)) or None})
        if opts:
            return opts
    # 9. Paragraph range from the instruction ("has seven paragraphs, A–G").
    # (Used by dropzone matching-information groups, which have no pool.)
    return []


def options_from_instruction_range(instruction):
    m = re.search(
        r"paragraphs?,?\s+([A-Z])\s*[–—-]\s*([A-Z])", instruction or "", re.IGNORECASE
    )
    if not m:
        m = re.search(
            r"sections?,?\s+([A-Z])\s*[–—-]\s*([A-Z])", instruction or "", re.IGNORECASE
        )
    if not m:
        return []
    a, b = m.group(1).upper(), m.group(2).upper()
    if ord(a) > ord(b):
        return []
    return [{"id": chr(c), "label": chr(c), "text": None} for c in range(ord(a), ord(b) + 1)]


def options_from_radio_values(chunk):
    vals = []
    for inp in find_all(chunk, tag="input"):
        if (inp.attrs.get("type") or "").lower() == "radio":
            v = (inp.attrs.get("value") or "").strip().upper()
            if v and v not in vals:
                vals.append(v)
    return [{"id": v, "label": v, "text": None} for v in vals]

# ---------------------------------------------------------------------------
# Item (stem) extraction: find the widget that references each qid and take
# the stem from its container.
# ---------------------------------------------------------------------------
_ITEM_CONTAINER_CLASSES = (
    "question-item",
    "match-question-item",
    "q-match-item",
    "completion-item",
    "match-row",
)


def _item_container(anchor):
    node = anchor.parent
    while node is not None and node.tag != "root":
        if node.tag == "tr":
            return node
        if node.tag == "div" and node.attrs.get("id", "").endswith("-section"):
            return node
        if node.tag == "div" and has_any_class(node, _ITEM_CONTAINER_CLASSES):
            return node
        if node.tag == "div" and has_class(node, "group"):
            # The group wrapper: stop and fall back to the immediate parent.
            return anchor.parent
        if node.tag == "div" and any(
            isinstance(c, Node) and c.tag == "p" for c in node.children
        ):
            # A div holding a <p> stem alongside the widget (e.g. the plain
            # <div style="margin-bottom:16px;"> MC items, or <li> MC items
            # whose parent <li> holds the stem <p>).
            return node
        if node.tag == "li" and any(
            isinstance(c, Node) and c.tag == "p" for c in node.children
        ):
            return node
        node = node.parent
    return anchor.parent


def _stem_from_container(container, qid):
    """Stem text for one question, from its item container."""
    # Preferred: first <p> (or .q-text / .label span) inside the container.
    for child in container.children:
        if not isinstance(child, Node):
            continue
        if child.tag == "p":
            return strip_leading_number(text_of(child))
        if child.tag == "span" and has_class(child, "q-text"):
            return strip_leading_number(text_of(child))
        if child.tag == "span" and has_class(child, "label"):
            return strip_leading_number(text_of(child))
    # Table row: first cell.
    if container.tag == "tr":
        cells = [c for c in container.children if isinstance(c, Node) and c.tag in ("td", "th")]
        if cells:
            return strip_leading_number(text_of(cells[0]))
    # #qN-section div: its <p>.
    p = find_first(container, tag="p")
    if p is not None:
        return strip_leading_number(text_of(p))
    # Fallback: container text minus widget descendant texts.
    return strip_leading_number(text_of(container))


def _paragraph_letter_from_text(s):
    m = re.search(r"(?:Paragraph|Section)\s+([A-Z])\b", s or "")
    return m.group(1) if m else None


def extract_items(chunk, qids, display_map, group_type, passage_dropzones, options):
    """Return the items list for one (sub-)task chunk."""
    items = []
    anchors = {}  # qid -> anchor element (input/select/dropzone)
    for el in iter_elements(chunk):
        if el.tag == "input":
            name = el.attrs.get("name") or ""
            if re.fullmatch(r"q\d+", name):
                anchors.setdefault(name, el)
        elif el.tag == "select":
            name = el.attrs.get("name") or ""
            if re.fullmatch(r"q\d+", name):
                anchors.setdefault(name, el)
        elif el.tag in ("span", "div"):
            qid = el.attrs.get("data-question") or el.attrs.get("data-target") or ""
            if re.fullmatch(r"q\d+", qid) and has_any_class(
                el, ("drop-target-summary", "drop-target-completion", "match-dropzone", "dropzone")
            ):
                anchors.setdefault(qid, el)

    for qid in qids:
        disp = display_map.get(qid)
        item = {"questionId": qid, "displayNumber": disp}
        if group_type == "heading-matching":
            para = None
            anchor = anchors.get(qid)
            if anchor is not None:
                container = _item_container(anchor)
                para = _paragraph_letter_from_text(text_of(container))
            if para is None:
                para = passage_dropzones.get(qid)
            item["paragraph"] = para
        elif group_type in (
            "matching-features",
            "matching-information",
            "classification",
            "matching-sentence-endings",
        ):
            anchor = anchors.get(qid)
            stem = ""
            if anchor is not None:
                stem = _stem_from_container(_item_container(anchor), qid)
            item["stem"] = stem
        elif group_type == "multiple-choice-single":
            anchor = anchors.get(qid)
            stem = ""
            opts = []
            if anchor is not None:
                container = _item_container(anchor)
                stem = _stem_from_container(container, qid)
                # Radio labels inside this question's container.
                for lab in find_all(container, tag="label"):
                    inp = find_first(lab, tag="input")
                    if inp is None or (inp.attrs.get("type") or "").lower() != "radio":
                        continue
                    if (inp.attrs.get("name") or "") != qid:
                        continue
                    val = (inp.attrs.get("value") or "").strip()
                    if len(val) == 1 and val.isalpha():
                        val = val.upper()  # some exams use lowercase a/b/c/d
                    txt = strip_leading_label(text_of(lab), val)
                    opts.append({"id": val, "label": val, "text": txt or None})
            item["stem"] = stem
            item["options"] = opts
        elif group_type in ("true-false-not-given", "yes-no-not-given"):
            anchor = anchors.get(qid)
            stmt = ""
            if anchor is not None:
                stmt = _stem_from_container(_item_container(anchor), qid)
            item["statement"] = stmt
        elif group_type == "short-answer":
            anchor = anchors.get(qid)
            stem = ""
            if anchor is not None:
                stem = _stem_from_container(_item_container(anchor), qid)
            item["stem"] = stem
        elif group_type == "summary-completion":
            # Phrase-bank variant (e.g. p3-high-229): sentence starts with
            # dropzones, answered from the phrase pool — no summary text.
            anchor = anchors.get(qid)
            if anchor is not None:
                container = _item_container(anchor)
                if has_any_class(container, ("match-question-item", "completion-item")):
                    stem = _stem_from_container(container, qid)
                    if stem:
                        item["stem"] = stem
        elif group_type == "diagram-labelling":
            # Label text in the diagram-input row itself, if any (usually
            # none — the row holds only the number and the input).
            label = None
            anchor = anchors.get(qid)
            if anchor is not None:
                row = anchor.parent
                t = strip_leading_number(text_of(row)) if row is not None else ""
                label = t or None
            item["label"] = label
        # Completion types and MC choose-2/3: items carry qid + display only;
        # blanks live in content segments, stem/options at group level.
        items.append(item)
    return items


# ---------------------------------------------------------------------------
# Completion content extraction
# ---------------------------------------------------------------------------
def _blocks_from_children(children, display_map, level=0):
    """Walk block-level children into [{heading, level, segments}] blocks."""
    blocks = []
    for child in children:
        if not isinstance(child, Node):
            continue
        if child.tag in ("h4", "h5", "h6"):
            blocks.append({"heading": text_of(child), "level": level, "segments": []})
        elif child.tag == "p":
            # A <p> that is only a styled subhead (<strong>/<u> text) is a
            # heading block, not body text.
            kids = [c for c in child.children if not (isinstance(c, str) and not c.strip())]
            if (
                len(kids) == 1
                and isinstance(kids[0], Node)
                and kids[0].tag in ("strong", "u", "em")
            ):
                blocks.append({"heading": text_of(child), "level": level, "segments": []})
                continue
            segs = segments_of(child, display_map)
            if segs:
                blocks.append({"heading": None, "level": level, "segments": segs})
        elif child.tag == "label":
            segs = segments_of(child, display_map)
            if segs:
                blocks.append({"heading": None, "level": level, "segments": segs})
        elif child.tag in ("ul", "ol"):
            for sub in child.children:
                if not isinstance(sub, Node):
                    continue
                if sub.tag == "li":
                    # Nested lists inside the li become deeper blocks.
                    li_kids = [c for c in sub.children if isinstance(c, Node) and c.tag in ("ul", "ol")]
                    segs = segments_of(sub, display_map)
                    if segs:
                        blocks.append({"heading": None, "level": level, "segments": segs})
                    for sub_ul in li_kids:
                        blocks.extend(_blocks_from_children([sub_ul], display_map, level + 1))
                elif sub.tag in ("ul", "ol"):
                    # A nested list as a direct sibling (not wrapped in an
                    # <li>), e.g. p1-low-112's notes: <ul><li>heading</li>
                    # <ul><li>points…</li></ul>…
                    blocks.extend(_blocks_from_children([sub], display_map, level + 1))
        elif child.tag == "div" and has_any_class(
            child, ("summary-text", "summary-completion", "notes-completion", "kelman-notes")
        ):
            blocks.extend(_blocks_from_children(list(child.children), display_map, level))
        elif child.tag == "div" and has_any_class(
            child, ("question-item", "sentence-completion-item", "completion-item")
        ):
            segs = segments_of(child, display_map)
            if segs:
                blocks.append({"heading": None, "level": level, "segments": segs})
        elif child.tag == "div":
            # Unknown div inside completion content: recurse if it holds blanks.
            if find_first(child, tag="input") is not None or find_first(
                child, tag="span", pred=lambda s: has_any_class(s, ("drop-target-summary", "drop-target-completion"))
            ) is not None:
                blocks.extend(_blocks_from_children(list(child.children), display_map, level))
    return blocks


def extract_text_content(chunk, display_map):
    """Content for summary / note / sentence / short-answer (text) groups."""
    # Content region: children after the instruction paragraphs.
    kids = [c for c in chunk.children if isinstance(c, Node)]
    start = 0
    for idx, child in enumerate(kids):
        if _child_has_widget(child):
            start = idx
            break
    else:
        start = len(kids)
    # Prefer a dedicated container if present.
    container = find_first(
        chunk,
        tag="div",
        pred=lambda d: has_any_class(d, ("summary-text", "summary-completion", "notes-completion", "kelman-notes")),
    )
    if container is not None:
        blocks = _blocks_from_children(list(container.children), display_map)
    else:
        blocks = _blocks_from_children(kids[start:], display_map)
    if not any(segments_have_blank(b.get("segments") or []) for b in blocks):
        # The body may be a table instead (e.g. note-completion presented as
        # a table in p1-low-47): fall back to table content.
        table = extract_table_content(chunk, display_map)
        if table.get("rows"):
            return table
    return {"kind": "text", "blocks": blocks}


def extract_table_content(chunk, display_map):
    table = None
    for t in find_all(chunk, tag="table"):
        if find_first(t, tag="input", pred=lambda i: (i.attrs.get("type") or "text") == "text"):
            table = t
            break
    if table is None:
        return {"kind": "table", "headers": [], "rows": []}
    headers = []
    rows = []
    for tr in find_all(table, tag="tr"):
        cells = [c for c in tr.children if isinstance(c, Node) and c.tag in ("td", "th")]
        if not cells:
            continue
        if all(c.tag == "th" for c in cells):
            headers = [text_of(c) for c in cells]
            continue
        rows.append([{"segments": segments_of(c, display_map, include_lists=True)} for c in cells])
    return {"kind": "table", "headers": headers, "rows": rows}


def extract_flow_content(chunk, display_map):
    step_classes = ("flowchart-box", "flow-box", "flow-item", "flowchart-item", "flow-node", "step", "flow-chart-box")
    steps = []
    step_nodes = [
        d
        for d in find_all(chunk, tag="div", pred=lambda d: has_any_class(d, step_classes))
        if not any(
            has_any_class(a, step_classes)
            for a in _ancestors(d)
            if a.tag == "div"
        )
    ]
    title = None
    container = find_first(
        chunk, tag="div", pred=lambda d: has_any_class(d, ("flowchart", "flow-chart"))
    )
    if container is not None:
        for child in container.children:
            if isinstance(child, Node) and child.tag in ("h4", "h5") and title is None:
                title = text_of(child)
    if title is None:
        # The title may be a direct <h4>/<h5> child of the group (e.g.
        # p1-low-127's "How ambergris is formed"), with the step boxes as
        # siblings rather than wrapped in a .flow-chart container.
        for child in chunk.children:
            if isinstance(child, Node) and child.tag in ("h4", "h5"):
                t = text_of(child)
                if t and not t.lower().startswith("question"):
                    title = t
                    break
    if not step_nodes and container is not None:
        # Steps are bare <p> children of the flow container.
        step_nodes = [c for c in container.children if isinstance(c, Node) and c.tag == "p"]
    for node in step_nodes:
        heading = None
        blocks = []
        if node.tag == "p":
            segs = segments_of(node, display_map, include_lists=True)
            if segs:
                blocks.append({"heading": None, "level": 0, "segments": segs})
        else:
            for child in node.children:
                if not isinstance(child, Node):
                    continue
                if child.tag in ("h5", "h6"):
                    heading = text_of(child)
                elif child.tag == "p":
                    segs = segments_of(child, display_map, include_lists=True)
                    if segs:
                        blocks.append({"heading": None, "level": 0, "segments": segs})
            if not blocks:
                segs = segments_of(node, display_map, include_lists=True)
                if segs:
                    blocks.append({"heading": None, "level": 0, "segments": segs})
        steps.append({"heading": heading, "blocks": blocks})
    return {"kind": "flow-chart", "title": title, "steps": steps}


def _ancestors(node):
    out = []
    n = node.parent
    while n is not None:
        out.append(n)
        n = n.parent
    return out


# ---------------------------------------------------------------------------
# Passage parsing
# ---------------------------------------------------------------------------
def parse_passage(block, meta_title):
    html = block.get("html") or block.get("bodyHtml") or ""
    root = parse_html(html)
    # Collect + strip heading-matching dropzones (4 markup variants).
    dropzones = {}  # qid -> paragraph letter
    for dz in find_all(
        root, tag="div", pred=lambda d: "dropzone" in " ".join(classes(d))
    ):
        qid = dz.attrs.get("data-question") or ""
        letter = dz.attrs.get("data-paragraph") or dz.attrs.get("data-section") or ""
        if not letter:
            letter = _paragraph_letter_from_text(text_of(dz)) or ""
        if re.fullmatch(r"q\d+", qid) and letter:
            dropzones[qid] = letter
        parent = dz.parent
        if parent is not None:
            parent.children = [c for c in parent.children if c is not dz]
    # Strip trailing junk containers.
    for junk in find_all(
        root,
        tag="div",
        pred=lambda d: has_class(d, "empty-space") or d.attrs.get("id") == "divider",
    ):
        parent = junk.parent
        if parent is not None:
            parent.children = [c for c in parent.children if c is not junk]

    title = None
    subtitle = None
    intro = None
    paragraphs = []
    seen_body_p = False
    for el in iter_elements(root):
        if el.tag == "h2":
            t = text_of(el)
            if not t.lower().startswith("reading passage") and title is None:
                title = t
            continue
        if el.tag == "h3":
            if title is None:
                title = text_of(el)
            continue
        if el.tag in ("h4", "h5", "h6"):
            t = text_of(el)
            if not t:
                continue
            if not seen_body_p:
                if subtitle is None:
                    subtitle = t
                else:
                    paragraphs.append({"letter": None, "text": t, "role": "subhead"})
            else:
                paragraphs.append({"letter": None, "text": t, "role": "subhead"})
            continue
        if el.tag == "p":
            t = text_of(el)
            if not t:
                continue
            if t.startswith("You should spend about 20 minutes"):
                intro = t
                continue
            seen_body_p = True
            # Leading <strong>X</strong> is the paragraph letter.
            letter = None
            first_el = None
            for c in el.children:
                if isinstance(c, str):
                    if c.strip():
                        break
                    continue
                first_el = c
                break
            if (
                first_el is not None
                and first_el.tag == "strong"
                and re.fullmatch(r"[A-Z]", collapse(raw_text_of(first_el)) or "")
            ):
                letter = collapse(raw_text_of(first_el))
                rest = "".join(
                    raw_text_of(c) for c in el.children if c is not first_el
                )
                t = collapse(rest)
            paragraphs.append({"letter": letter, "text": t, "role": "paragraph"})
    if title is None:
        title = meta_title
    return (
        {
            "title": title,
            "subtitle": subtitle,
            "intro": intro,
            "paragraphs": paragraphs,
        },
        dropzones,
    )


# ---------------------------------------------------------------------------
# One task chunk -> converted (sub-)group dict
# ---------------------------------------------------------------------------
def convert_chunk(chunk, kind, qids, display_map, answer_key, passage_dropzones, ctx):
    heading, instruction = extract_heading_and_instruction(chunk)
    group_type = classify(chunk, kind, instruction, answer_key, qids)
    word_limit = parse_word_limit(instruction) or parse_word_limit(text_of(chunk))
    reuse_note = bool(
        re.search(
            r"you may (use|choose) any (option|letter|paragraph) more than once",
            text_of(chunk),
            re.IGNORECASE,
        )
    )
    out = {
        "type": group_type,
        "heading": heading,
        "instruction": instruction,
        "wordLimit": word_limit,
        "choiceSet": None,
        "options": None,
        "stem": None,
        "howMany": None,
        "isMultiSelect": False,
        "items": [],
        "content": None,
        "image": None,
    }
    if group_type == "unknown":
        ctx["errors"].append(
            f"{ctx['exam_id']}: group {ctx['group_id']} chunk {heading!r} "
            f"unclassified (kind={kind}); instruction={instruction[:160]!r}"
        )
        return out
    if group_type in ("true-false-not-given", "yes-no-not-given"):
        out["choiceSet"] = radio_choice_set(chunk)
    # Shared option pool (matching / endings / classification / summary-bank).
    if group_type in (
        "heading-matching",
        "matching-features",
        "matching-information",
        "matching-sentence-endings",
        "classification",
        "summary-completion",
    ):
        opts = extract_pool_options(chunk)
        if not opts and group_type == "matching-information":
            opts = options_from_instruction_range(instruction)
        if not opts and group_type in ("matching-features", "matching-information"):
            opts = options_from_radio_values(chunk)
        out["options"] = opts or None
        if group_type == "summary-completion" and opts:
            # Word-bank groups answer with an option id (letter or word).
            out["options"] = opts
    # Diagram image.
    img = find_first(chunk, tag="img")
    if img is not None:
        src = img.attrs.get("src") or ""
        fname = src.split("/")[-1]
        out["image"] = {"file": fname, "alt": img.attrs.get("alt") or None}
        ctx["media_refs"].append(
            (ctx["exam_id"], ctx["group_id"], fname, img.attrs.get("alt") or None, list(qids))
        )
    # MC choose-2/3: shared stem + options + howMany.
    if group_type == "multiple-choice-choose-2-3":
        out["isMultiSelect"] = True
        # Stem: leading <p>s after the "Choose TWO/THREE ..." line.
        _, instr = extract_heading_and_instruction(chunk)
        stem = None
        parts = [p for p in _leading_paragraphs(chunk)]
        choose_idx = None
        for i, p in enumerate(parts):
            if re.search(r"choose (two|three)", p, re.IGNORECASE):
                choose_idx = i
                break
        if choose_idx is not None and choose_idx + 1 < len(parts):
            stem = collapse(" ".join(parts[choose_idx + 1:]))
        elif choose_idx is not None:
            # Single-paragraph case: "Choose THREE correct answers. <stem>"
            # (p1-medium-247, p2-medium-245, p2-medium-248).
            m = re.match(
                r"(?is)^\s*choose\s+(two|three)\b[^.]*\.\s*(.+)$",
                parts[choose_idx],
            )
            if m:
                stem = collapse(m.group(2))
        elif parts:
            stem = parts[-1] if len(parts) > 1 else None
        if stem is None:
            # The stem may live inside a .question-item <p> (p1-medium-247,
            # p2-medium-245, p2-medium-248, p2-high-250) rather than as a
            # leading paragraph.
            for p in find_all(chunk, tag="p"):
                t = text_of(p)
                if not t or re.search(r"choose (two|three)", t, re.IGNORECASE):
                    continue
                if t.rstrip().endswith("?"):
                    stem = t
                    break
            if stem is None:
                for p in find_all(chunk, tag="p"):
                    t = text_of(p)
                    if t and not re.search(r"choose (two|three)", t, re.IGNORECASE):
                        stem = t
                        break
        out["stem"] = stem
        opts = []
        for lab in find_all(chunk, tag="label"):
            inp = find_first(lab, tag="input")
            if inp is None or (inp.attrs.get("type") or "").lower() != "checkbox":
                continue
            val = (inp.attrs.get("value") or "").strip()
            txt = strip_leading_label(text_of(lab), val)
            if val and all(o["id"] != val for o in opts):
                opts.append({"id": val, "label": val, "text": txt or None})
        out["options"] = opts or None
        limit = None
        for el in iter_elements(chunk):
            if "data-limit" in el.attrs:
                try:
                    limit = int(el.attrs["data-limit"])
                except ValueError:
                    pass
                break
        if limit is not None:
            out["howMany"] = limit
        elif len(qids) > 1:
            out["howMany"] = len(qids)
        else:
            key = answer_key.get(qids[0]) if qids else None
            out["howMany"] = len(key) if isinstance(key, list) else 1
        if limit is not None and len(qids) > 1 and limit != len(qids):
            ctx["warnings"].append(
                f"{ctx['exam_id']}: MC2 data-limit {limit} != #questions {len(qids)}"
            )
    # Content for completion types.
    if group_type in ("summary-completion", "note-completion", "sentence-completion"):
        out["content"] = extract_text_content(chunk, display_map)
        if group_type == "summary-completion":
            # Phrase-bank variant: no summary text, just sentence starts
            # with dropzones (p3-high-229). Items carry the stems instead.
            blocks = (out["content"] or {}).get("blocks") or []
            has_blanks = any(
                segments_have_blank(b.get("segments") or []) for b in blocks
            ) or (out["content"] or {}).get("kind") == "table"
            if not has_blanks:
                out["content"] = None
    elif group_type == "table-completion":
        out["content"] = extract_table_content(chunk, display_map)
    elif group_type == "flow-chart":
        out["content"] = extract_flow_content(chunk, display_map)
    # Items.
    out["items"] = extract_items(
        chunk, qids, display_map, group_type, passage_dropzones, out["options"]
    )
    if group_type == "short-answer":
        # If no question-item stems were found, fall back to text content.
        if all(not (it.get("stem") or "") for it in out["items"]):
            out["content"] = extract_text_content(chunk, display_map)
    return out


def _leading_paragraphs(chunk):
    parts = []
    for child in chunk.children:
        if not isinstance(child, Node):
            continue
        if _child_has_widget(child):
            break
        if child.tag == "p":
            t = text_of(child)
            if t:
                parts.append(t)
    return parts


def unwrap_chunk(node):
    """Descend into a lone <div class="group"> wrapper (the usual group
    envelope: leadHtml's <h3>Questions</h3> + one div.group holding the real
    content), so instruction/heading extraction sees direct children."""
    while True:
        divs = [
            c
            for c in node.children
            if isinstance(c, Node) and c.tag == "div" and has_class(c, "group")
        ]
        others = [
            c
            for c in node.children
            if isinstance(c, Node)
            and not (c.tag == "div" and has_class(c, "group"))
        ]
        if len(divs) == 1 and all(o.tag in ("h2", "h3", "h4") for o in others):
            node = divs[0]
        else:
            return node


def split_chunks(root, group_qids, display_map, exam_id, group_id, ctx):
    """Split a group's HTML into task chunks. Nested div.question-group divs
    (the 5 leadHtml exams + p3-medium-162) each become one chunk; otherwise
    the whole group is one chunk."""
    nested = [
        d
        for d in find_all(root, tag="div", pred=lambda d: has_class(d, "question-group"))
    ]
    # Keep innermost only (drop a wrapper that contains another).
    innermost = []
    for d in nested:
        if not any(
            other is not d and _is_descendant(other, d) for other in nested
        ):
            innermost.append(d)
    if not innermost:
        return [(root, list(group_qids))]
    # Assign qids to chunks via the chunk heading's display numbers.
    disp_to_qid = {}
    for qid, disp in display_map.items():
        for n in expand_display_value(disp):
            disp_to_qid[n] = qid
    chunks = []
    seen = []
    for div in innermost:
        heading, _ = extract_heading_and_instruction(div)
        nums = parse_display_numbers_from_heading(heading)
        qids = [disp_to_qid[n] for n in nums if n in disp_to_qid]
        if not qids:
            # Fallback: qids referenced by widgets inside the chunk.
            qids = []
            for el in iter_elements(div):
                name = ""
                if el.tag in ("input", "select"):
                    name = el.attrs.get("name") or ""
                elif el.tag in ("span", "div"):
                    name = el.attrs.get("data-question") or el.attrs.get("data-target") or ""
                if re.fullmatch(r"q\d+", name) and name in group_qids and name not in qids:
                    qids.append(name)
            if not qids:
                # Last resort: joined checkbox name (q11-12-13 / q1_2).
                for el in iter_elements(div):
                    if el.tag == "input":
                        for part in re.split(r"[-_]", el.attrs.get("name") or ""):
                            if re.fullmatch(r"q\d+", part) and part in group_qids and part not in qids:
                                qids.append(part)
        qids = [q for q in group_qids if q in qids]
        chunks.append((div, qids))
        seen.extend(qids)
    if sorted(seen) != sorted(group_qids):
        ctx["errors"].append(
            f"{exam_id}: {group_id} nested-chunk qid split {sorted(seen)} != "
            f"group qids {sorted(group_qids)}"
        )
    return chunks


def _is_descendant(node, ancestor):
    n = node.parent
    while n is not None:
        if n is ancestor:
            return True
        n = n.parent
    return False

# ---------------------------------------------------------------------------
# Explanations
# ---------------------------------------------------------------------------
def load_explanations(expl_dir, exam_id, exam_qids, display_map, ctx):
    path = expl_dir / f"{exam_id}.js"
    result = {
        "hasFile": False,
        "noteType": None,
        "passageNotes": [],
        "sections": [],
        "byQuestion": {},
    }
    if not path.exists():
        ctx["gaps"].append(f"{exam_id}: no explanation file upstream")
        return result
    data = load_js_payload(path, ".register(")
    result["hasFile"] = True
    meta = data.get("meta") or {}
    result["noteType"] = meta.get("noteType")
    result["passageNotes"] = [
        {"label": n.get("label"), "text": n.get("text")}
        for n in data.get("passageNotes") or []
    ]
    for sec in data.get("questionExplanations") or []:
        qr = sec.get("questionRange")
        section = {
            "sectionTitle": sec.get("sectionTitle"),
            "mode": sec.get("mode"),
            "questionRange": (
                {"start": qr.get("start"), "end": qr.get("end")} if isinstance(qr, dict) else None
            ),
            "text": sec.get("text"),
            "items": [],
        }
        for it in sec.get("items") or []:
            qid = it.get("questionId")
            qnum = it.get("questionNumber")
            section["items"].append(
                {"questionId": qid, "questionNumber": qnum, "text": it.get("text")}
            )
            if qid in exam_qids:
                if qid in result["byQuestion"]:
                    ctx["warnings"].append(
                        f"{exam_id}: duplicate explanation item for {qid}"
                    )
                else:
                    result["byQuestion"][qid] = it.get("text")
                # Cross-check questionNumber against the display map.
                disp = display_map.get(qid)
                if isinstance(qnum, int) and disp is not None:
                    nums = expand_display_value(disp)
                    if nums and qnum not in nums and qnum != min(nums):
                        ctx["warnings"].append(
                            f"{exam_id}: explanation item {qid} questionNumber "
                            f"{qnum} != display {disp}"
                        )
            else:
                ctx["warnings"].append(
                    f"{exam_id}: explanation item references unknown {qid}"
                )
        result["sections"].append(section)
    return result


# ---------------------------------------------------------------------------
# Exam conversion
# ---------------------------------------------------------------------------
FREQ_MAP = {
    "high": "高频",
    "高频": "高频",
    "次高频": "高频",
    "medium": "中频",
    "中频": "中频",
    "low": "低频",
    "低频": "低频",
}


def clean_exam_title(title):
    """Strip the Chinese translation / annotations out of an exam title
    (v32: the library shows clean English titles only). The upstream
    titles carry a Chinese translation after the English ('A Brief
    History of Tea 茶叶简史'), sometimes a frequency marker in
    full-width brackets ('...【高】'), and a few carry a date or author
    note prefix ('1018纸笔 ...', 'P3 (ds做出来的) - ...'). The 4
    question titles whose '?' became '_' get the '?' back.
    (v33: also drop the '[Pretest]' tag, empty '()' pairs and stray
    '·' separators — upstream annotations, not part of the title.)
    """
    if not title:
        return title
    # Explicit clean titles for the messy ones the general rule cannot
    # handle (date / author-note prefixes).
    overrides = {
        "Science and Filmmaking 电影科学(CGI)": "Science and Filmmaking (CGI)",
        "Tasmania’s Museum of Old and New Art 塔斯马尼亚古今艺术博物馆 MONA": "Tasmania's Museum of Old and New Art MONA",
        "1018纸笔 Looking for inspiration 寻找灵感": "Looking for inspiration",
        "1025纸笔Speaking of Nothing [Pretest] 闲聊的意义": "Speaking of Nothing",
        "1025纸笔Translating a key to international understanding 翻译的艺术": "Translating a key to international understanding",
        "1115纸笔Should we stop eating meat 是否应该吃素": "Should we stop eating meat",
        "（无题目）  Music Language We All Speak 音乐语言": "Music Language We All Speak",
        "P3 (ds做出来的) - Music Language We All Speak 音乐语言": "Music Language We All Speak",
    }
    if title in overrides:
        return overrides[title]
    title = title.replace("_", "?")
    cjk = re.compile(r"[\u4e00-\u9fff]")
    fullwidth = re.compile(r"[\uff00-\uffef\u3000-\u303f]")
    out = []
    i = 0
    while i < len(title):
        ch = title[i]
        if cjk.match(ch) or fullwidth.match(ch):
            j = i
            while j < len(title) and (cjk.match(title[j]) or fullwidth.match(title[j])):
                j += 1
            prev = out[-1] if out else ""
            nxt = title[j] if j < len(title) else ""
            if prev and not prev.isspace() and nxt and not nxt.isspace():
                out.append(" ")
            i = j
        else:
            out.append(ch)
            i += 1
    title = "".join(out)
    # v33: drop the '[Pretest]' tag, empty '()' pairs and stray '·'
    # separators — upstream annotations, not part of the title.
    title = title.replace("[Pretest]", "")
    title = re.sub(r"\s*\(\s*\)", "", title)
    title = re.sub(r"^\s*·\s*|\s*·\s*$", "", title)
    return re.sub(r"\s+", " ", title).strip()


def convert_exam(exam_id, exam, manifest_entry, expl_dir, ctx):
    ctx["exam_id"] = exam_id
    meta = exam.get("meta") or {}
    passage_block = (exam.get("passage") or {}).get("blocks") or []
    if len(passage_block) != 1:
        ctx["errors"].append(f"{exam_id}: expected 1 passage block, got {len(passage_block)}")
        passage_block = passage_block[:1]
    passage, dropzones = parse_passage(
        passage_block[0] if passage_block else {}, meta.get("title")
    )
    if not passage["paragraphs"]:
        ctx["errors"].append(f"{exam_id}: passage has no paragraphs")

    display_map = exam.get("questionDisplayMap") or {}
    question_order = exam.get("questionOrder") or []
    raw_key = exam.get("answerKey") or {}

    # Convert groups first (types are needed to normalise answer keys).
    groups_out = []
    derived_types = []
    for group in exam.get("questionGroups") or []:
        ctx["group_id"] = group.get("groupId")
        html = (group.get("leadHtml") or "") + (group.get("bodyHtml") or "")
        root = unwrap_chunk(parse_html(html))
        qids = list(group.get("questionIds") or [])
        chunks = split_chunks(root, qids, display_map, exam_id, group.get("groupId"), ctx)
        if len(chunks) == 1:
            chunk, cqids = chunks[0]
            conv = convert_chunk(
                chunk, group.get("kind"), cqids, display_map, raw_key, dropzones, ctx
            )
            conv = {"groupId": group.get("groupId"), "kind": group.get("kind"), **conv}
            groups_out.append(conv)
            if conv["type"] != "mixed":
                derived_types.append(conv["type"])
        else:
            sub = []
            for chunk, cqids in chunks:
                if not cqids:
                    ctx["errors"].append(
                        f"{exam_id}: {group.get('groupId')} empty sub-task chunk"
                    )
                    continue
                conv = convert_chunk(
                    chunk, group.get("kind"), cqids, display_map, raw_key, dropzones, ctx
                )
                sub.append(conv)
                derived_types.append(conv["type"])
            groups_out.append(
                {
                    "groupId": group.get("groupId"),
                    "kind": group.get("kind"),
                    "type": "mixed",
                    "heading": None,
                    "instruction": "",
                    "wordLimit": None,
                    "choiceSet": None,
                    "options": None,
                    "stem": None,
                    "howMany": None,
                    "isMultiSelect": False,
                    "items": [],
                    "content": None,
                    "image": None,
                    "subGroups": sub,
                }
            )

    # Answer key (normalised; group type per qid for the roman-numeral rule).
    qid_to_type = {}
    for g in groups_out:
        if g["type"] == "mixed":
            for sg in g.get("subGroups") or []:
                for it in sg["items"]:
                    qid_to_type[it["questionId"]] = sg["type"]
        else:
            for it in g["items"]:
                qid_to_type[it["questionId"]] = g["type"]
    answer_key = {}
    for qid in question_order:
        if qid not in raw_key:
            ctx["errors"].append(f"{exam_id}: {qid} missing from answerKey")
            continue
        answer_key[qid] = fix_answer_key(
            exam_id, qid, raw_key[qid], qid_to_type.get(qid)
        )
    for qid in raw_key:
        if qid not in question_order:
            ctx["errors"].append(f"{exam_id}: answerKey has extra {qid}")

    # Explanations.
    explanations = load_explanations(
        expl_dir, exam_id, set(question_order), display_map, ctx
    )

    # Media for this exam.
    media = []
    for (eid, gid, fname, alt, qids) in ctx["media_refs"]:
        if eid != exam_id:
            continue
        media.append(
            {
                "file": fname,
                "sourceFile": fname,
                "alt": alt,
                "groupId": gid,
                "questionIds": qids,
            }
        )

    freq_raw = meta.get("frequency") or manifest_entry.get("frequency")
    frequency = FREQ_MAP.get(freq_raw)
    if frequency is None:
        ctx["errors"].append(f"{exam_id}: unknown frequency {freq_raw!r}")

    # Dedup derived types preserving group order.
    seen_types = []
    for t in derived_types:
        if t not in seen_types:
            seen_types.append(t)

    return {
        "examId": exam_id,
        "title": clean_exam_title(meta.get("title") or manifest_entry.get("title")),
        "category": meta.get("category") or manifest_entry.get("category"),
        "frequency": frequency,
        "difficultyScore": manifest_entry.get("difficultyScore"),
        "questionTypes": seen_types,
        "passage": passage,
        "groups": groups_out,
        "questionOrder": question_order,
        "answerKey": answer_key,
        "displayMap": display_map,
        "explanations": explanations,
        "media": media,
    }


# ---------------------------------------------------------------------------
# Validation (runs over the converted exams; failures exit non-zero)
# ---------------------------------------------------------------------------
def validate(exams, ctx):
    n_groups = 0
    n_questions = 0
    type_counts = {}
    for ex in exams:
        eid = ex["examId"]
        n_groups += len(ex["groups"])
        n_questions += len(ex["questionOrder"])
        if set(ex["answerKey"]) != set(ex["questionOrder"]):
            ctx["errors"].append(f"{eid}: answerKey keys != questionOrder")
        if set(ex["displayMap"]) != set(ex["questionOrder"]):
            ctx["errors"].append(f"{eid}: displayMap keys != questionOrder")
        for g in ex["groups"]:
            types_here = (
                [sg["type"] for sg in g["subGroups"]] if g["type"] == "mixed" else [g["type"]]
            )
            for t in types_here:
                type_counts[t] = type_counts.get(t, 0) + 1
            _validate_group(ex, g, ctx)
    ctx["counts"] = {
        "exams": len(exams),
        "groups": n_groups,
        "questions": n_questions,
        "typeCounts": type_counts,
    }
    if n_groups != EXPECTED_GROUPS:
        ctx["errors"].append(f"groups {n_groups} != expected {EXPECTED_GROUPS}")
    if n_questions != EXPECTED_QUESTIONS:
        ctx["errors"].append(f"questions {n_questions} != expected {EXPECTED_QUESTIONS}")


def _validate_group(ex, g, ctx):
    eid = ex["examId"]
    display_map = ex["displayMap"]
    answer_key = ex["answerKey"]

    def check_task(task, label):
        t = task["type"]
        if t == "unknown":
            ctx["errors"].append(f"{eid}: {label} unclassified")
            return
        qids = [it["questionId"] for it in task["items"]]
        if not qids:
            ctx["errors"].append(f"{eid}: {label} ({t}) has no items")
            return
        for it in task["items"]:
            qid = it["questionId"]
            if display_map.get(qid) != it.get("displayNumber"):
                ctx["errors"].append(
                    f"{eid}: {label} {qid} displayNumber mismatch"
                )
            if qid not in answer_key:
                ctx["errors"].append(f"{eid}: {label} {qid} has no answerKey entry")
        if t == "heading-matching":
            for it in task["items"]:
                if not it.get("paragraph"):
                    ctx["errors"].append(
                        f"{eid}: {label} heading item {it['questionId']} has no paragraph"
                    )
            if not task.get("options"):
                ctx["errors"].append(f"{eid}: {label} heading group has no options")
        if t in ("matching-features", "matching-information", "classification",
                "matching-sentence-endings"):
            if not task.get("options"):
                ctx["errors"].append(f"{eid}: {label} ({t}) has no options")
            for it in task["items"]:
                if not (it.get("stem") or "").strip():
                    ctx["errors"].append(
                        f"{eid}: {label} {it['questionId']} ({t}) has empty stem"
                    )
        if t == "multiple-choice-single":
            for it in task["items"]:
                if not (it.get("stem") or "").strip():
                    ctx["errors"].append(f"{eid}: {label} MC {it['questionId']} empty stem")
                if not it.get("options"):
                    ctx["errors"].append(f"{eid}: {label} MC {it['questionId']} no options")
        if t == "multiple-choice-choose-2-3":
            if not task.get("options"):
                ctx["errors"].append(f"{eid}: {label} MC2 has no options")
            if not task.get("howMany"):
                ctx["errors"].append(f"{eid}: {label} MC2 has no howMany")
            if not (task.get("stem") or "").strip():
                ctx["warnings"].append(f"{eid}: {label} MC2 has no shared stem")
        if t in ("true-false-not-given", "yes-no-not-given"):
            if not task.get("choiceSet"):
                ctx["errors"].append(f"{eid}: {label} ({t}) has no choiceSet")
            for it in task["items"]:
                if not (it.get("statement") or "").strip():
                    ctx["errors"].append(f"{eid}: {label} {it['questionId']} empty statement")
        if t in ("summary-completion", "note-completion", "sentence-completion",
                "table-completion", "flow-chart"):
            # Phrase-bank summaries (p3-high-229) have sentence-start items
            # and no blanks in text; they validate on stems instead.
            if t == "summary-completion" and task.get("content") is None:
                for it in task["items"]:
                    if not (it.get("stem") or "").strip():
                        ctx["errors"].append(
                            f"{eid}: {label} phrase-bank summary {it['questionId']} has no stem"
                        )
                if not task.get("options"):
                    ctx["errors"].append(f"{eid}: {label} phrase-bank summary has no options")
                return
            content = task.get("content") or {}
            blanks = _content_blanks(content)
            # Normally one blank per question. Exception: a question with
            # several input fields whose key is a list of the same length
            # (p3-low-83 q8 ['inspiration','elaboration'], p3-low-187 q7
            # ['breathing','eating']) — one blank per list element.
            from collections import Counter as _Counter
            actual, expected = _Counter(blanks), _Counter(qids)
            bad = False
            for qid in set(list(actual) + list(expected)):
                if actual[qid] == expected[qid]:
                    continue
                key = answer_key.get(qid)
                if (
                    isinstance(key, list)
                    and actual[qid] == len(key)
                    and expected[qid] == 1
                ):
                    ctx.setdefault("multi_blank", []).append(
                        f"{eid}: {label} {qid} has {actual[qid]} blanks for "
                        f"list key {key}"
                    )
                    continue
                bad = True
            if bad or set(actual) - set(expected):
                ctx["errors"].append(
                    f"{eid}: {label} ({t}) blanks {sorted(blanks)} != qids {sorted(qids)}"
                )
            if t in ("summary-completion", "note-completion", "sentence-completion",
                    "table-completion", "flow-chart") and task.get("wordLimit") is None:
                # Word-bank groups (options present) have no word limit by
                # design — only warn for free-text completion groups.
                if not task.get("options"):
                    ctx["warnings"].append(f"{eid}: {label} ({t}) has no word-limit hint")
        if t == "diagram-labelling":
            if not task.get("image"):
                ctx["errors"].append(f"{eid}: {label} diagram group has no image")
        if t == "short-answer":
            for it in task["items"]:
                if not (it.get("stem") or "").strip() and not task.get("content"):
                    ctx["errors"].append(
                        f"{eid}: {label} short-answer {it['questionId']} has no stem"
                    )
        # Answer keys must be answerable from the options (letter/roman types).
        if t in ("heading-matching", "matching-features", "matching-information",
                "classification", "matching-sentence-endings",
                "multiple-choice-single"):
            opt_ids = set()
            if task.get("options"):
                opt_ids = {o["id"] for o in task["options"]}
            elif t == "multiple-choice-single":
                opt_ids = set()
                for it in task["items"]:
                    opt_ids |= {o["id"] for o in it.get("options") or []}
            for it in task["items"]:
                key = answer_key.get(it["questionId"])
                vals = key if isinstance(key, list) else [key]
                for v in vals:
                    if isinstance(v, str) and len(v) == 1 and v.isalpha():
                        if v not in opt_ids and v.upper() not in opt_ids and v.lower() not in opt_ids:
                            ctx["errors"].append(
                                f"{eid}: {label} {it['questionId']} key {v!r} "
                                f"not in options {sorted(opt_ids)}"
                            )
                    elif isinstance(v, str) and ROMAN_RE.match(v.lower()):
                        if v not in opt_ids and v.lower() not in opt_ids:
                            ctx["errors"].append(
                                f"{eid}: {label} {it['questionId']} key {v!r} "
                                f"not in options {sorted(opt_ids)}"
                            )
        if t in ("true-false-not-given", "yes-no-not-given"):
            allowed = {"TRUE", "FALSE", "NOT GIVEN"} if t == "true-false-not-given" else {"YES", "NO", "NOT GIVEN"}
            for it in task["items"]:
                key = answer_key.get(it["questionId"])
                if isinstance(key, str) and key.strip().upper() not in allowed:
                    ctx["errors"].append(
                        f"{eid}: {label} {it['questionId']} key {key!r} not in {sorted(allowed)}"
                    )

    if g["type"] == "mixed":
        for i, sg in enumerate(g.get("subGroups") or []):
            check_task(sg, f"{g['groupId']} sub-task {i + 1}")
    else:
        check_task(g, g["groupId"])


def _content_blanks(content):
    blanks = []
    kind = content.get("kind")
    if kind == "text":
        for b in content.get("blocks") or []:
            blanks.extend(blanks_in_segments(b.get("segments") or []))
    elif kind == "table":
        for row in content.get("rows") or []:
            for cell in row:
                blanks.extend(blanks_in_segments(cell.get("segments") or []))
    elif kind == "flow-chart":
        for step in content.get("steps") or []:
            for b in step.get("blocks") or []:
                blanks.extend(blanks_in_segments(b.get("segments") or []))
    return blanks


# ---------------------------------------------------------------------------
# Media
# ---------------------------------------------------------------------------
def handle_media(exams, zip_dir, media_dir, ctx):
    src_media = zip_dir / "assets" / "generated" / "reading-exams" / "media"
    media_dir.mkdir(parents=True, exist_ok=True)
    refs = {}  # source filename -> (exam_id, group_id, alt, qids)
    for ex in exams:
        for m in ex["media"]:
            refs[m["sourceFile"]] = (ex["examId"], m["groupId"], m["alt"], m["questionIds"])
    copied = []
    for fname in sorted(refs):
        src = src_media / fname
        if not src.exists():
            ctx["errors"].append(f"media source missing: {fname}")
            continue
        if fname.lower().endswith(".avif"):
            dest_name = fname.rsplit(".", 1)[0] + ".png"
            dest = media_dir / dest_name
            ok = _convert_avif(src, dest, ctx)
            if not ok:
                dest = media_dir / fname
                shutil.copyfile(src, dest)
                dest_name = fname
                ctx["warnings"].append(
                    f"AVIF conversion failed for {fname}; copied as-is"
                )
            ctx["media"].append(
                {"source": fname, "file": dest_name, "converted": ok}
            )
        else:
            dest = media_dir / fname
            shutil.copyfile(src, dest)
            dest_name = fname
            ctx["media"].append(
                {"source": fname, "file": dest_name, "converted": False}
            )
        copied.append(dest_name)
        # Rewrite the file names in the JSON to the bundled names.
        for ex in exams:
            for m in ex["media"]:
                if m["sourceFile"] == fname:
                    m["file"] = dest_name
            for g in ex["groups"]:
                if g.get("image") and g["image"]["file"] == fname:
                    g["image"]["file"] = dest_name
                for sg in g.get("subGroups") or []:
                    if sg.get("image") and sg["image"]["file"] == fname:
                        sg["image"]["file"] = dest_name
    # The termite .svg is an unreferenced orphan: intentionally not copied.
    return copied


def _convert_avif(src, dest, ctx):
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        ctx["warnings"].append("ffmpeg not found; AVIF copied as-is")
        return False
    r = subprocess.run(
        [ffmpeg, "-y", "-v", "error", "-i", str(src), str(dest)],
        capture_output=True,
        text=True,
    )
    if r.returncode != 0 or not dest.exists() or dest.stat().st_size == 0:
        ctx["warnings"].append(f"ffmpeg AVIF conversion failed: {r.stderr.strip()}")
        return False
    if dest.read_bytes()[:8] != b"\x89PNG\r\n\x1a\n":
        ctx["warnings"].append("ffmpeg output is not a valid PNG")
        return False
    return True


# ---------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------
def build_report(exams, ctx):
    counts = ctx["counts"]
    lines = []
    lines.append("# IELTS Atlas — exam data conversion report")
    lines.append("")
    lines.append("Source: IELTS-practice v0.6.3.2 (`/tmp/ielts-zip`, read-only).")
    lines.append("Converter: `tools/convert_exams.py`. Output: `IELTSAtlasApp/Exams.json`.")
    lines.append("")
    lines.append("## Coverage")
    lines.append("")
    lines.append(f"- Exams: **{counts['exams']}/{EXPECTED_EXAMS}**")
    lines.append(f"- Groups: **{counts['groups']}/{EXPECTED_GROUPS}**")
    lines.append(f"- Questions: **{counts['questions']}/{EXPECTED_QUESTIONS}**")
    n_keyed = sum(len(ex["answerKey"]) for ex in exams)
    lines.append(f"- Questions with an answerKey entry: **{n_keyed}/{counts['questions']}**")
    mixed = sum(1 for ex in exams for g in ex["groups"] if g["type"] == "mixed")
    sub_tasks = sum(
        len(g.get("subGroups") or [])
        for ex in exams
        for g in ex["groups"]
        if g["type"] == "mixed"
    )
    lines.append(
        f"- Groups with a derived true type: **{counts['groups'] - mixed} single-type + "
        f"{mixed} mixed** (the {mixed} mixed groups split into {sub_tasks} typed "
        f"sub-tasks, so {counts['groups'] - mixed + sub_tasks} typed units in total)"
    )
    lines.append("")
    lines.append("## Derived true types (per group; mixed groups counted via sub-tasks)")
    lines.append("")
    lines.append("| Type | Groups/sub-tasks |")
    lines.append("|---|---|")
    for t, n in sorted(counts["typeCounts"].items(), key=lambda kv: -kv[1]):
        lines.append(f"| {t} | {n} |")
    lines.append("")
    lines.append(
        "Reconciliation with the phase-1 archaeology matrix (660 groups): the "
        "archaeology counted each of the 6 multi-task groups once, while this "
        f"converter emits their {sub_tasks} sub-tasks individually, so the "
        f"typed-unit total is {counts['groups'] - mixed + sub_tasks} = 660 − 6 "
        f"+ {sub_tasks}. The 6 multi-task groups are: "
        + ", ".join(sorted(ctx["mixed_groups"]))
        + "."
    )
    lines.append("")
    lines.append("## Answer-key fix (verified data bug)")
    lines.append("")
    lines.append(
        "- `p1-low-34` q11: upstream key `'4/four'` can never be answered correctly "
        "(the upstream comparator treats it as one token). Fixed to `[\"4\", \"four\"]` "
        "(alternatives)."
    )
    lines.append("")
    if ctx.get("multi_blank"):
        lines.append("## Multi-blank questions (one question, several input fields)")
        lines.append("")
        lines.append(
            "These questions have one `questionId` but two text fields in the "
            "source HTML; the answer key is a list of the same length, and the "
            "fields are the list's parts in order (upstream scores them by "
            "order-insensitive set equality against the key). The JSON keeps one "
            "`blank` segment per field, all with the same `questionId`."
        )
        lines.append("")
        for m in sorted(set(ctx["multi_blank"])):
            lines.append(f"- {m}")
        lines.append("")
    lines.append("## Explanations")
    lines.append("")
    no_file = [g for g in ctx["gaps"] if "no explanation file" in g]
    lines.append(f"- Exams with no explanation file: {len(no_file)} — " + ", ".join(no_file))
    zero_sections = [
        ex["examId"] for ex in exams if not ex["explanations"]["sections"]
    ]
    zero_with_file = [
        ex["examId"]
        for ex in exams
        if ex["explanations"]["hasFile"] and not ex["explanations"]["sections"]
    ]
    lines.append(
        f"- Exams with zero explanation sections: {len(zero_sections)} "
        f"({len(zero_with_file)} with files + p3-low-240, which has no file) — "
        + ", ".join(zero_sections)
    )
    empty_notes = [
        ex["examId"] for ex in exams if not ex["explanations"]["passageNotes"]
    ]
    empty_with_file = [
        ex["examId"]
        for ex in exams
        if ex["explanations"]["hasFile"] and not ex["explanations"]["passageNotes"]
    ]
    lines.append(
        f"- Exams with empty passageNotes: {len(empty_notes)} "
        f"({len(empty_with_file)} with files + p3-low-240) — "
        + ", ".join(empty_notes)
    )
    missing_items = []
    for ex in exams:
        have = set(ex["explanations"]["byQuestion"])
        missing = [q for q in ex["questionOrder"] if q not in have]
        if missing:
            missing_items.append((ex["examId"], len(missing), missing))
    total_missing = sum(n for _, n, _ in missing_items)
    missing_with_file = sum(
        n for eid, n, _ in missing_items if eid != "p3-low-240"
    )
    # 3-way split of the missing questions.
    zero_section_exams = {
        ex["examId"] for ex in exams if not ex["explanations"]["sections"]
    }
    in_zero = sum(
        n for eid, n, _ in missing_items if eid in zero_section_exams
    )
    mc2_in_partial = 0
    for ex in exams:
        if ex["examId"] in zero_section_exams:
            continue
        miss = {
            q
            for q in ex["questionOrder"]
            if q not in ex["explanations"]["byQuestion"]
        }
        for g in ex["groups"]:
            tasks = [g] if g["type"] != "mixed" else g["subGroups"]
            for t in tasks:
                if t["type"] == "multiple-choice-choose-2-3":
                    mc2_in_partial += len(
                        [it for it in t["items"] if it["questionId"] in miss]
                    )
    other_partial = total_missing - in_zero - mc2_in_partial
    lines.append(
        f"- Questions with no explanation item: **{total_missing}/{counts['questions']}** "
        f"across {len(missing_items)} exams (expected upstream gaps, not failures; "
        f"{missing_with_file} among the 238 exams with files + all 14 of "
        f"p3-low-240's questions):"
    )
    lines.append(
        f"  - {in_zero} in exams with no explanation sections at all (genuinely "
        "absent upstream: the 21 exams with files but zero sections + p3-low-240)."
    )
    lines.append(
        f"  - {mc2_in_partial} multiple-choice choose-2/3 items in exams that do "
        "have sections: their explanation exists as the section's `text` (one block "
        "explaining a pair/triple, e.g. '答案 14：A … 答案 15：D'), but the converter "
        "does not split such blocks into per-question items, so they are absent from "
        "`byQuestion`. The app should show the section text for these questions."
    )
    lines.append(
        f"  - {other_partial} other parse misses (p2-medium-10 heading-matching q1–q7, "
        "p2-low-102 q1–q13, p3-low-166 q14, p3-medium-183 q13): the section text is "
        "present but the per-question items could not be mapped; same fallback applies."
    )
    for eid, n, qs in missing_items:
        lines.append(f"  - {eid}: {n} missing ({', '.join(qs)})")
    lines.append("")
    lines.append("## Media")
    lines.append("")
    for m in ctx["media"]:
        conv = "converted AVIF → PNG" if m["converted"] else "copied as-is"
        lines.append(f"- `{m['source']}` → `Media/{m['file']}` ({conv})")
    lines.append(
        "- `p3-low-175-termite-mound-diagram.svg` is an unreferenced orphan; not bundled."
    )
    lines.append("")
    lines.append("## Spot checks (verified by hand against the JSON)")
    lines.append("")
    for s in ctx["spot_checks"]:
        lines.append(f"- {s}")
    lines.append("")
    if ctx["warnings"]:
        lines.append("## Warnings (non-fatal)")
        lines.append("")
        for w in ctx["warnings"]:
            lines.append(f"- {w}")
        lines.append("")
    if ctx["gaps"]:
        lines.append("## Gaps (whitelisted, non-fatal)")
        lines.append("")
        for g in ctx["gaps"]:
            lines.append(f"- {g}")
        lines.append("")
    if ctx["errors"]:
        lines.append("## ERRORS")
        lines.append("")
        for e in ctx["errors"]:
            lines.append(f"- {e}")
        lines.append("")
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main(argv=None):
    ap = argparse.ArgumentParser(description="Convert IELTS-practice exams to JSON.")
    ap.add_argument("--zip-dir", default="/tmp/ielts-zip")
    ap.add_argument("--out", default="IELTSAtlasApp/Exams.json")
    ap.add_argument("--media-dir", default="IELTSAtlasApp/Media")
    ap.add_argument("--report", default="tools/conversion-report.md")
    args = ap.parse_args(argv)

    root = Path(__file__).resolve().parent.parent
    zip_dir = Path(args.zip_dir)
    out_path = Path(args.out)
    media_dir = Path(args.media_dir)
    report_path = Path(args.report)
    if not out_path.is_absolute():
        out_path = root / out_path
    if not media_dir.is_absolute():
        media_dir = root / media_dir
    if not report_path.is_absolute():
        report_path = root / report_path

    ctx = {
        "errors": [],
        "warnings": [],
        "gaps": [],
        "media": [],
        "media_refs": [],
        "counts": {},
        "mixed_groups": [],
        "spot_checks": [],
    }

    exams_dir = zip_dir / "assets" / "generated" / "reading-exams"
    expl_dir = zip_dir / "assets" / "generated" / "reading-explanations"
    manifest = load_js_payload(exams_dir / "manifest.js", "const manifest =")
    if len(manifest) != EXPECTED_EXAMS:
        ctx["errors"].append(f"manifest has {len(manifest)} exams, expected {EXPECTED_EXAMS}")

    exams = []
    for exam_id in manifest:
        exam = load_js_payload(exams_dir / f"{exam_id}.js", ".register(")
        exams.append(
            convert_exam(exam_id, exam, manifest[exam_id], expl_dir, ctx)
        )

    # Record the mixed (multi-task) groups for the report.
    for ex in exams:
        for g in ex["groups"]:
            if g["type"] == "mixed":
                ctx["mixed_groups"].append(
                    f"{ex['examId']} {g['groupId']} "
                    f"({', '.join(sg['type'] for sg in g['subGroups'])})"
                )

    validate(exams, ctx)
    handle_media(exams, zip_dir, media_dir, ctx)

    # Spot checks are filled in by hand after review; see conversion-report.md.
    ctx["spot_checks"] = [
        "p1-high-01 (A Brief History of Tea, P1): passage = 8 paragraphs lettered A–H "
        "(title + intro present); group-1 heading-matching: pool i–x with correct heading "
        "texts, items q1–q8 mapped to paragraphs A–H; group-2 matching-features: pool A–G "
        "countries (China, Japan, Portugal, Holland, France, England, Russia) with 5 "
        "statement stems; answerKey q1–q13 correct (q1='viii', q9='D'); explanations "
        "present for all 13 questions, 8 passageNotes.",
        "p1-low-34 (The Slow Food Organization, P1): passage = 6 unlabelled paragraphs "
        "(letter null — correct, no letters upstream); group-1 TFNG with choiceSet TFNG and "
        "6 statements; group-2 table-completion: headers ['', 'Taste', 'Quantities sold', "
        "'Cost'], blanks q7–q9 in cells, wordLimit ONE WORD ONLY; group-3 short-answer "
        "stems q10–q13 (wordLimit ONE WORD AND/OR A NUMBER); q11 key is the fixed "
        "['4', 'four']; explanations present for all 13 questions, 6 passageNotes.",
        "p3-medium-162 (Jean Piaget, P3): passage = 12 unlabelled paragraphs; group-1 is "
        "the mixed mega-group, split into 3 sub-tasks: multiple-choice-single q1–q5 "
        "(display 27–31, stems + options A–D), summary-completion q6–q10 (display 32–36, "
        "word bank of 9 words with letter labels A–I, blank segments in the summary text), "
        "yes-no-not-given q11–q14 (display 37–40, choiceSet YNNG); answerKey and displayMap "
        "27–40 correct; explanations present for all 14 questions, 11 passageNotes.",
    ]

    out_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "schemaVersion": "IELTSAtlasExamsV1",
        "source": {"project": "sallowayma-git/IELTS-practice", "version": "v0.6.3.2"},
        "examCount": len(exams),
        "exams": exams,
    }
    out_path.write_text(
        json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )

    report = build_report(exams, ctx)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(report, encoding="utf-8")
    print(report)
    print(f"Wrote {out_path} ({out_path.stat().st_size} bytes)")
    print(f"Wrote {report_path}")
    if ctx["errors"]:
        print(f"\nFAILED with {len(ctx['errors'])} error(s).", file=sys.stderr)
        return 1
    print("\nOK: coverage complete.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
