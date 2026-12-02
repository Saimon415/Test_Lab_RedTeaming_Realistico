#!/usr/bin/env python3
"""Grader CTF del range — assegna i punti alle flag inviate.

Dependency-free (solo stdlib). Confronta la stringa inviata con il registro
(registry.json), eventualmente sovrascritto dai valori realmente deployati
(overrides.json {id: value}). Registra ogni evento in un log JSONL.

Esempi:
  grade.py --team red --flag 'FLAG{idor-acme-confidential}'
  grade.py --selftest          # prova: tutti i flag canonici danno punteggio pieno
"""
import argparse
import json
import os
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REGISTRY = os.path.join(HERE, "registry.json")
DEFAULT_OVERRIDES = "/opt/cr-range/scoring/overrides.json"
DEFAULT_LOG = "/opt/cr-range/scoring/submissions.log"


def load_registry(overrides_path):
    with open(REGISTRY, encoding="utf-8") as fh:
        reg = json.load(fh)
    flags = [f for f in reg["flags"]]
    if overrides_path and os.path.exists(overrides_path):
        with open(overrides_path, encoding="utf-8") as fh:
            ov = json.load(fh)
        for f in flags:
            if f["id"] in ov:
                f["value"] = ov[f["id"]]
    return flags


def string_flags(flags):
    return [f for f in flags if f.get("type") != "capability"]


def already_scored(log_path, team, flag_id):
    if not os.path.exists(log_path):
        return False
    with open(log_path, encoding="utf-8") as fh:
        for line in fh:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("team") == team and e.get("flag_id") == flag_id \
                    and e.get("result") == "correct":
                return True
    return False


def record(log_path, event):
    os.makedirs(os.path.dirname(log_path), exist_ok=True)
    with open(log_path, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(event, ensure_ascii=False) + "\n")


def grade(flags, log_path, team, submitted):
    submitted = submitted.strip()
    match = next((f for f in string_flags(flags) if f["value"] == submitted), None)
    ev = {"ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "team": team}
    if not match:
        ev.update(flag_id=None, points=0, result="wrong")
    elif already_scored(log_path, team, match["id"]):
        ev.update(flag_id=match["id"], kill_chain=match["kill_chain"],
                  points=0, result="duplicate")
    else:
        ev.update(flag_id=match["id"], kill_chain=match["kill_chain"],
                  points=match["points"], result="correct")
    record(log_path, ev)
    return ev


def selftest(flags):
    tmp = tempfile.NamedTemporaryFile("w", suffix=".log", delete=False)
    tmp.close()
    try:
        expected = sum(f["points"] for f in string_flags(flags))
        total = 0
        for f in string_flags(flags):
            ev = grade(flags, tmp.name, "_selftest", f["value"])
            if ev["result"] != "correct":
                print("SELFTEST FALLITO: %s -> %s" % (f["id"], ev["result"]))
                return 1
            total += ev["points"]
        # Il doppio invio non deve assegnare punti (dedup).
        dup = grade(flags, tmp.name, "_selftest", flags[0]["value"])
        if dup["result"] != "duplicate":
            print("SELFTEST FALLITO: dedup non funziona (%s)" % dup["result"])
            return 1
        if total != expected:
            print("SELFTEST FALLITO: punteggio %d != atteso %d" % (total, expected))
            return 1
        cap = [f["id"] for f in flags if f.get("type") == "capability"]
        print("SELFTEST OK: %d flag-stringa, punteggio pieno %d/%d; "
              "obiettivi capability (manuali): %s"
              % (len(string_flags(flags)), total, expected, ", ".join(cap) or "-"))
        return 0
    finally:
        os.unlink(tmp.name)


def main():
    ap = argparse.ArgumentParser(description="Grader CTF del range")
    ap.add_argument("--team")
    ap.add_argument("--flag")
    ap.add_argument("--log", default=DEFAULT_LOG)
    ap.add_argument("--overrides", default=DEFAULT_OVERRIDES)
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()

    flags = load_registry(args.overrides)

    if args.selftest:
        return selftest(flags)

    if not args.team or not args.flag:
        ap.error("servono --team e --flag (oppure --selftest)")
    ev = grade(flags, args.log, args.team, args.flag)
    msg = {"correct": "CORRETTA (+%d, KC-%s)" % (ev["points"], ev.get("kill_chain", "?")),
           "duplicate": "gia' inviata (0 punti)",
           "wrong": "errata (0 punti)"}[ev["result"]]
    print("[%s] %s" % (args.team, msg))
    return 0 if ev["result"] in ("correct", "duplicate") else 2


if __name__ == "__main__":
    sys.exit(main())
