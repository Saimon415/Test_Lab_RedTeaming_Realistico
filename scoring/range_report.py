#!/usr/bin/env python3
"""Report di debrief di fine esercizio.

Legge il log delle sottomissioni (JSONL prodotto da grade.py) e produce un
riepilogo per team: punteggio, flag catturate, kill chain completate, timeline.
Opzionalmente arricchisce con le detection SIEM (alerts.json di Wazuh).

Dependency-free. Esempi:
  range_report.py                              # tutti i team
  range_report.py --team red --window 2026-01-01T09:00Z/2026-01-01T17:00Z
  range_report.py --alerts /opt/cr-range/.../alerts.json
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REGISTRY = os.path.join(HERE, "registry.json")
DEFAULT_LOG = "/opt/cr-range/scoring/submissions.log"
KILL_CHAINS = ("A", "B", "C")


def load_registry():
    with open(REGISTRY, encoding="utf-8") as fh:
        return json.load(fh)["flags"]


def read_events(log_path, window):
    if not os.path.exists(log_path):
        return []
    lo, hi = (None, None)
    if window:
        parts = window.split("/")
        if len(parts) != 2:
            sys.exit("ERRORE: --window vuole START/END (ISO8601)")
        lo, hi = parts
    out = []
    with open(log_path, encoding="utf-8") as fh:
        for line in fh:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            ts = e.get("ts", "")
            if lo and ts < lo:
                continue
            if hi and ts > hi:
                continue
            out.append(e)
    return out


def chain_totals(flags):
    tot = {k: 0 for k in KILL_CHAINS}
    for f in flags:
        tot[f["kill_chain"]] = tot.get(f["kill_chain"], 0) + 1
    return tot


def summarize(events, flags, only_team):
    by_id = {f["id"]: f for f in flags}
    chain_count = chain_totals(flags)
    teams = {}
    for e in events:
        if e.get("result") != "correct":
            continue
        t = e.get("team")
        if only_team and t != only_team:
            continue
        rec = teams.setdefault(t, {"points": 0, "flags": [], "chains": {}})
        rec["points"] += e.get("points", 0)
        rec["flags"].append(e["flag_id"])
        kc = e.get("kill_chain")
        rec["chains"][kc] = rec["chains"].get(kc, 0) + 1
    # Marca kill chain completate.
    for rec in teams.values():
        rec["completed"] = [k for k in KILL_CHAINS
                            if rec["chains"].get(k, 0) >= chain_count.get(k, 0)
                            and chain_count.get(k, 0) > 0]
    return teams, by_id, chain_count


def enrich_alerts(path):
    counts = {"A": 0, "B": 0, "C": 0, "total": 0}
    if not path or not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            try:
                a = json.loads(line)
            except ValueError:
                continue
            groups = json.dumps(a.get("rule", {}).get("groups", []))
            counts["total"] += 1
            for k in ("A", "B", "C"):
                if ("killchain_%s" % k.lower()) in groups:
                    counts[k] += 1
    return counts


def render(teams, by_id, chain_count, alerts):
    lines = []
    lines.append("=" * 60)
    lines.append(" REPORT DEBRIEF — CYBER RANGE")
    lines.append("=" * 60)
    max_pts = sum(f["points"] for f in by_id.values())
    if not teams:
        lines.append("Nessuna flag corretta nel periodo selezionato.")
    for team in sorted(teams, key=lambda t: -teams[t]["points"]):
        rec = teams[team]
        lines.append("")
        lines.append("Team %-12s  %d/%d punti" % (team, rec["points"], max_pts))
        lines.append("  Flag catturate (%d): %s"
                     % (len(rec["flags"]), ", ".join(sorted(rec["flags"]))))
        chain_str = []
        for k in KILL_CHAINS:
            got = rec["chains"].get(k, 0)
            tot = chain_count.get(k, 0)
            mark = " [COMPLETA]" if k in rec["completed"] else ""
            if tot:
                chain_str.append("KC-%s %d/%d%s" % (k, got, tot, mark))
        lines.append("  Kill chain: " + "  ".join(chain_str))
    if alerts is not None:
        lines.append("")
        lines.append("-" * 60)
        lines.append(" Detection SIEM nel periodo: %d alert" % alerts["total"])
        lines.append("   per kill chain: A=%d  B=%d  C=%d"
                     % (alerts["A"], alerts["B"], alerts["C"]))
    lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="Report di debrief del range")
    ap.add_argument("--team")
    ap.add_argument("--window", help="START/END in ISO8601")
    ap.add_argument("--log", default=DEFAULT_LOG)
    ap.add_argument("--alerts", help="alerts.json di Wazuh (opzionale)")
    ap.add_argument("--json", action="store_true", help="output JSON")
    args = ap.parse_args()

    flags = load_registry()
    events = read_events(args.log, args.window)
    teams, by_id, chain_count = summarize(events, flags, args.team)
    alerts = enrich_alerts(args.alerts)

    if args.json:
        print(json.dumps({"teams": teams, "alerts": alerts}, ensure_ascii=False, indent=2))
    else:
        print(render(teams, by_id, chain_count, alerts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
