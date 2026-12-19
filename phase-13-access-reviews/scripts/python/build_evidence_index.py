"""Build the audit evidence index for DanotechInc's access controls.

Reads config/audit-evidence-map.json (control -> evidence file patterns), finds the newest
matching file for each pattern across the repository, and writes:

  evidence/audit/<date>-evidence-index.md   for people: one row per control, with links
  evidence/audit/<date>-evidence-index.csv  for Phase 17 (framework mapping)

Status per control:
  Evidenced  every required pattern has a file, and the newest is recent enough
  Stale      evidence exists but the newest file is older than staleAfterDays
  Missing    a required pattern matches nothing

It also checks the SoD exception register (policy AC-12): every exception has a
justification, compensating control and two approvers, and expires within 6 months of
today and not in the past.

Exit code 1 if any control is Missing or an exception breaks AC-12, so it can gate a PR.

Usage (from the repository root or anywhere):
    python phase-13-access-reviews/scripts/python/build_evidence_index.py
    python phase-13-access-reviews/scripts/python/build_evidence_index.py --as-of 2026-12-21
"""
from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from datetime import date, datetime, timedelta
from pathlib import Path

PHASE = Path(__file__).resolve().parents[2]
REPO = PHASE.parent
STAMP = re.compile(r"(20\d{6})")


def file_date(path: Path) -> date:
    """The date stamp in the file name if there is one, otherwise the modification date."""
    m = STAMP.search(path.name)
    if m:
        try:
            return datetime.strptime(m.group(1), "%Y%m%d").date()
        except ValueError:
            pass
    return datetime.fromtimestamp(path.stat().st_mtime).date()


def newest(pattern: str) -> Path | None:
    hits = [p for p in REPO.glob(pattern) if p.is_file()]
    return max(hits, key=lambda p: (file_date(p), p.name)) if hits else None


def policy_statements() -> dict[str, str]:
    """Control id -> first sentence of its statement, from the access control policy."""
    text = (REPO / "phase-03-rbac-design" / "access-control-policy.md").read_text(encoding="utf-8")
    out = {}
    for m in re.finditer(r"\*\*(AC-\d{2})\. ([^*]+)\*\*", text):
        out[m.group(1)] = m.group(2).strip().rstrip(".")
    return out


def check_exceptions(as_of: date) -> list[str]:
    problems = []
    path = REPO / "phase-03-rbac-design" / "model" / "sod-exceptions.csv"
    with path.open(encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            ex = row["ExceptionId"]
            for col in ("Justification", "CompensatingControl"):
                if not row.get(col, "").strip():
                    problems.append(f"{ex}: no {col}")
            if len([a for a in row.get("ApprovedBy", "").split(";") if a.strip()]) < 2:
                problems.append(f"{ex}: needs the business owner AND the CISO as approvers")
            try:
                expires = datetime.strptime(row["Expires"], "%Y-%m-%d").date()
            except ValueError:
                problems.append(f"{ex}: no valid expiry date")
                continue
            if expires < as_of:
                problems.append(f"{ex}: expired on {expires}; renew (with approvals) or remove the conflict")
            elif expires > as_of + timedelta(days=183):
                problems.append(f"{ex}: expires {expires}, more than 6 months away")
    return problems


def rel(p: Path) -> str:
    return p.relative_to(REPO).as_posix()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--as-of", type=lambda s: datetime.strptime(s, "%Y-%m-%d").date(), default=date.today())
    args = ap.parse_args()

    cfg = json.loads((PHASE / "config" / "audit-evidence-map.json").read_text(encoding="utf-8"))
    stale_days = cfg["staleAfterDays"]
    statements = policy_statements()

    rows = []
    for c in cfg["controls"]:
        found, missing = [], []
        for pattern in c["required"]:
            hit = newest(pattern)
            (found if hit else missing).append(hit or pattern)
        supporting = [h for h in (newest(p) for p in c.get("supporting", [])) if h]
        if missing:
            status = "Missing"
        elif min(file_date(p) for p in found) < args.as_of - timedelta(days=stale_days):
            status = "Stale"
        else:
            status = "Evidenced"
        rows.append({
            "Control": c["id"],
            "Statement": statements.get(c["id"], c["title"]),
            "Owner": c["owner"],
            "Status": status,
            "Evidence": "; ".join(rel(p) for p in found),
            "Supporting": "; ".join(rel(p) for p in supporting),
            "Missing": "; ".join(missing),
            "NewestEvidence": max((file_date(p) for p in found + supporting), default="").__str__(),
        })

    exceptions = check_exceptions(args.as_of)

    out = PHASE / "evidence" / "audit"
    out.mkdir(parents=True, exist_ok=True)
    stamp = args.as_of.strftime("%Y%m%d")
    with (out / f"{stamp}-evidence-index.csv").open("w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)

    icon = {"Evidenced": "✅", "Stale": "🟡", "Missing": "❌"}
    lines = [
        f"# Audit evidence index ({args.as_of:%d %B %Y})",
        "",
        "Generated by `phase-13-access-reviews/scripts/python/build_evidence_index.py` from "
        "`config/audit-evidence-map.json`. Links point to the newest file for each pattern.",
        "",
        "| Control | Statement | Owner | Status | Evidence |",
        "|---|---|---|---|---|",
    ]
    for r in rows:
        links = [f"[{Path(p).name}](../../../{p})" for p in r["Evidence"].split("; ") if p]
        links += [f"_{Path(p).name}_ (supporting)" for p in r["Supporting"].split("; ") if p]
        if r["Missing"]:
            links += [f"**missing:** `{m}`" for m in r["Missing"].split("; ")]
        lines.append(f"| {r['Control']} | {r['Statement']} | {r['Owner']} | {icon[r['Status']]} {r['Status']} | {'<br>'.join(links)} |")
    counts = {s: sum(r["Status"] == s for r in rows) for s in icon}
    lines += ["", f"**{counts['Evidenced']} evidenced, {counts['Stale']} stale, {counts['Missing']} missing** of {len(rows)} controls.", ""]
    lines += ["## SoD exception register (AC-12)", ""]
    lines += [f"- ❌ {p}" for p in exceptions] or ["- ✅ Every exception is justified, has a compensating control, two approvers, and a valid expiry within 6 months."]
    (out / f"{stamp}-evidence-index.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    for r in rows:
        print(f"{r['Control']:6} {r['Status']:10} {r['Missing'] or r['Evidence'][:90]}")
    for p in exceptions:
        print(f"AC-12  EXCEPTION  {p}")
    print(f"\nWrote {rel(out / f'{stamp}-evidence-index.md')} and .csv")
    return 1 if counts["Missing"] or exceptions else 0


if __name__ == "__main__":
    sys.exit(main())
