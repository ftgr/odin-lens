from __future__ import annotations


def format_violations(violations: list[str], limit: int) -> str:
    if not violations:
        return ""
    shown = violations[: max(limit, 1)]
    text = "\n".join(f"  - {item}" for item in shown)
    if len(violations) > len(shown):
        text += f"\n  ... and {len(violations) - len(shown)} more (--max-failures)"
    return text
