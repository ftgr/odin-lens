"""Deterministic, compiler-acceptable snippets for the lexer differential test.

The generator produces complete single-file programs so `odin check <file>
-file` can accept them. It deliberately favours valid constructs: invalid
literals already have unit tests and would only be skipped by the oracle.
"""

from __future__ import annotations

import random

INT_LITERALS = (
    "0",
    "42",
    "1_000_000",
    "0xFF",
    "0b1010",
    "0o755",
)

FLOAT_LITERALS = (
    "1.5",
    "1e9",
    "1E-9",
    "2.5e+3",
    "0hffff",
)

STRING_LITERALS = (
    r'"hello"',
    r'"a\"b"',
    r'"line\nbreak"',
    r'"\x41\u00e9"',
    r"`raw\n`",
    '"""\nline one\nline two\n"""',
)

RUNE_LITERALS = (
    "'a'",
    "'é'",
    r"'\n'",
)

BINARY_OPS = ("+", "-", "*", "&", "|", "&~")

COMMENTS = (
    "// line comment",
    "/* block comment */",
    "/* outer /* nested */ comment */",
)


def generate(seed: int, count: int) -> list[str]:
    rng = random.Random(seed)
    snippets: list[str] = []
    for index in range(count):
        snippets.append(_one(rng, index))
    return snippets


def _one(rng: random.Random, index: int) -> str:
    left = rng.choice(INT_LITERALS)
    right = rng.choice(INT_LITERALS)
    op = rng.choice(BINARY_OPS)
    flt = rng.choice(FLOAT_LITERALS)
    text = rng.choice(STRING_LITERALS)
    raw = rng.choice(STRING_LITERALS)
    rune = rng.choice(RUNE_LITERALS)
    comment = rng.choice(COMMENTS)

    # Every statement is valid Odin for the Linux/amd64 target. The integer
    # expression is parenthesised so operator precedence cannot produce a type
    # error from mixed untyped literals.
    return f"""package snippet

// snippet {index}
main :: proc() {{
\t{comment}
\ta := ({left} {op} {right})
\tb := {flt}
\ts := {text}
\tt := {raw}
\tr := {rune}
\t_ = a
\t_ = b
\t_ = s
\t_ = t
\t_ = r
}}
"""
