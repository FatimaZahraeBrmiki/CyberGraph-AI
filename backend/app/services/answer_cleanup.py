"""Normalise a raw Ollama answer before it is validated and returned.

Local models such as ``qwen3.5:4b`` occasionally emit the same answer twice,
prefix the text with ``Answer:``/``Answer`` (sometimes even echoing the whole
evidence block) or repeat Markdown section headings. This module has a single
job: turn one raw completion into exactly one answer, without deleting content
that merely *looks* repeated.

Order of operations:

1. Strip a leading ``Answer:`` label the model copied from the prompt.
2. Detect a verbatim duplication of the whole answer, then of the tail block.
3. Remove a second copy of an identical sentence inside one paragraph.
4. Remove a later section whose content repeats an earlier section verbatim.
5. Tidy the blank lines left behind.

Every removal is reported in :attr:`NormalizedAnswer.removed` so callers (and
tests) can check that normalisation never deletes unique content.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field

# "answer" written alone on its line is a label: "Answer:", "**Answer:**",
# "__Answer:__". The closing emphasis may sit before or after the colon.
ANSWER_PREFIX_RE = re.compile(
    r"^\s*(?:\*\*|__)?\s*answer\b\s*(?:[:\uff1a-]\s*)?(?:\*\*|__)?\s*[:\uff1a-]?\s*",
    re.IGNORECASE,
)
FENCE_RE = re.compile(r"^\s*```")
HEADING_RE = re.compile(r"^\s{0,3}(#{1,6})\s*(.+?)\s*#*\s*$")
MARKER_RE = re.compile(r"\[E\d+\]")
SENTENCE_END_RE = re.compile(r"[.!?](?:\s|$)")

# A repeated block is only removed when it is long enough and carries at least
# one evidence marker (or a real sentence). Short fragments are never dropped.
_MIN_BLOCK_CHARS = 80
_MIN_BLOCK_MARKERS = 1


@dataclass
class NormalizedAnswer:
    text: str
    removed: list[str] = field(default_factory=list)

    @property
    def changed(self) -> bool:
        return bool(self.removed)


def strip_answer_prefix(text: str) -> str:
    """Remove a leading ``Answer:``/``Answer`` label the model echoed.

    Only a bare label is removed: the Markdown heading ``## Answer`` used by
    the answer format is real content and must be preserved. A label followed
    by ``:`` is removed even when the content stays on the same line.
    """
    if not text:
        return ""
    first_line, separator, rest = text.partition("\n")
    match = ANSWER_PREFIX_RE.match(first_line)
    if not match:
        return text
    remainder = first_line[match.end():].lstrip()
    if remainder.startswith("#"):
        return text
    if not remainder.strip():
        return rest.lstrip("\n")
    # A bare label ("Answer", "**Answer**") with the content on the next line.
    label = first_line[: match.end()].strip().strip("*").strip()
    if label.rstrip(":\uff1a").strip().lower() == "answer" and not label.endswith((":", "\uff1a")):
        remainder_next = rest.lstrip("\n")
        if remainder_next:
            return remainder_next
    return remainder + (separator + rest if separator else "")


def _marker_count(chunk: str) -> int:
    return len(MARKER_RE.findall(chunk))


def _paragraph_spans(lines: list[str]) -> list[tuple[int, int]]:
    spans: list[tuple[int, int]] = []
    start = -1
    for index, line in enumerate(lines):
        if line.strip():
            if start < 0:
                start = index
        elif start >= 0:
            spans.append((start, index))
            start = -1
    if start >= 0:
        spans.append((start, len(lines)))
    return spans


def _is_significant(text: str) -> bool:
    stripped = text.strip()
    if len(stripped) < _MIN_BLOCK_CHARS:
        return False
    return _marker_count(stripped) >= _MIN_BLOCK_MARKERS or SENTENCE_END_RE.search(stripped) is not None


def _remove_tail_duplicate(lines: list[str]) -> list[str] | None:
    """Truncate the answer when its tail repeats an earlier block verbatim."""
    spans = _paragraph_spans(lines)
    if len(spans) < 2:
        return None
    def block(start: int, end: int) -> list[str]:
        # The model may restart its repeat with a fresh "Answer:" label; that
        # label is not content, so it must not hide the duplication.
        body = [line.strip() for line in lines[start:end]]
        while body and not body[0]:
            body.pop(0)
        if body:
            body[0] = strip_answer_prefix(body[0])
        return body

    for tail_index in range(len(spans) - 1, 0, -1):
        tail_start, tail_end = spans[tail_index]
        tail = block(tail_start, tail_end)
        for head_index in range(tail_index):
            head_start, head_end = spans[head_index]
            if block(head_start, head_end) != tail:
                continue
            if not _is_significant("\n".join(tail)):
                continue
            return lines[:tail_start]
    return None


def _collapse_duplicate_sentences(lines: list[str]) -> tuple[list[str], int]:
    """Remove a second copy of the same sentence inside one paragraph."""
    output: list[str] = []
    removed = 0
    in_fence = False
    for line in lines:
        if FENCE_RE.match(line):
            in_fence = not in_fence
            output.append(line)
            continue
        if in_fence or not line.strip():
            output.append(line)
            continue
        sentences = re.split(r"(?<=[.!?])\s+", line)
        kept: list[str] = []
        seen: set[str] = set()
        dropped = 0
        for sentence in sentences:
            key = " ".join(sentence.split()).lower()
            significant = len(key) >= 40 or _marker_count(sentence) >= 2
            if significant and key in seen:
                dropped += 1
                continue
            if significant:
                seen.add(key)
            kept.append(sentence)
        removed += dropped
        output.append(" ".join(kept) if dropped else line)
    return output, removed


def _drop_duplicate_sections(lines: list[str]) -> tuple[list[str], int]:
    """Remove a later section whose body repeats an earlier section verbatim."""
    sections: list[tuple[str, int, int]] = []
    current: tuple[str, int] | None = None
    in_fence = False
    for index, line in enumerate(lines):
        if FENCE_RE.match(line):
            in_fence = not in_fence
            continue
        heading = None if in_fence else HEADING_RE.match(line)
        if heading:
            if current is not None:
                sections.append((current[0], current[1], index))
            current = (heading.group(2).strip().lower(), index)
    if current is not None:
        sections.append((current[0], current[1], len(lines)))
    if len(sections) < 2:
        return lines, 0

    drop: set[int] = set()
    removed = 0
    seen: dict[str, str] = {}
    for title, start, end in sections:
        body = " ".join(" ".join(lines[start + 1:end]).split())
        if not body:
            continue
        if title in seen and len(body) > 60 and seen[title][:200] == body[:200]:
            drop.update(range(start, end))
            removed += 1
            continue
        seen[title] = body
    if not removed:
        return lines, 0
    return [line for index, line in enumerate(lines) if index not in drop], removed


def _tidy(lines: list[str]) -> list[str]:
    tidied: list[str] = []
    for line in lines:
        if not line.strip() and (not tidied or not tidied[-1].strip()):
            continue
        tidied.append(line.rstrip())
    while tidied and not tidied[-1].strip():
        tidied.pop()
    while tidied and not tidied[0].strip():
        tidied.pop(0)
    return tidied


def normalize_answer(raw: str) -> NormalizedAnswer:
    """Return the single, clean answer for one raw completion."""
    if not raw:
        return NormalizedAnswer(text="")
    text = raw.replace("\r\n", "\n").strip()
    removed: list[str] = []

    stripped = strip_answer_prefix(text)
    if stripped != text:
        removed.append("leading Answer: label")
        text = stripped.strip()
    if not text:
        return NormalizedAnswer(text="", removed=removed)

    # The whole answer emitted twice, character for character.
    if len(text) >= 40 and len(text) % 2 == 0:
        half = len(text) // 2
        left, right = text[:half].strip(), text[half:].strip()
        if left and left == right:
            removed.append("verbatim duplicated answer")
            text = left

    lines = text.split("\n")
    while True:
        trimmed = _remove_tail_duplicate(lines)
        if trimmed is None:
            break
        removed.append("duplicated block")
        lines = _tidy(trimmed)
        if not lines:
            break

    lines, dropped_sentences = _collapse_duplicate_sentences(lines)
    if dropped_sentences:
        removed.append("duplicated sentence")

    lines, dropped_sections = _drop_duplicate_sections(lines)
    if dropped_sections:
        removed.append("duplicated section")

    text = "\n".join(_tidy(lines)).strip()
    return NormalizedAnswer(text=text, removed=removed)

