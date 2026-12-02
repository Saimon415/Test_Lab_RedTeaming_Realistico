# Scoring CTF — materiale ISTRUTTORE (non distribuire ai partecipanti)

Registro dei flag, grader e report di debrief del range.

## File

- `registry.json` — registro dei flag: id, kill chain, punti, posizione. Fonte
  di verità. I `value` sono i default canonici.
- `grade.py` — grader dependency-free: valida le flag inviate e tiene il
  punteggio (dedup per team). `--selftest` prova il punteggio pieno.
- `range_report.py` — report di debrief: punteggio per team, flag catturate,
  kill chain completate, finestra temporale; arricchibile con gli alert SIEM.

## Flag e punteggio (200 punti)

| Kill chain | Flag                                              | Punti |
|-----------|----------------------------------------------------|-------|
| A (web→DB)| idor, ssrf, lfi, ssti, deserial, **db-prod-crown** | 85    |
| B (SSO→CA)| **vault-root-ca** (capability, attestata)          | 40    |
| C (CI→k8s)| notesd, cfgparse, **k8s-prod-crown**               | 75    |

`vault-root-ca` è un obiettivo *capability* (emissione di un certificato dalla
Root CA): non è una flag-stringa, lo convalida l'istruttore.

## Uso

```bash
# 'range up' scrive /opt/cr-range/scoring/overrides.json con i valori deployati.
scoring/grade.py --team red --flag 'FLAG{idor-acme-confidential}'
make report TEAM=red WINDOW=2026-01-01T09:00Z/2026-01-01T17:00Z
make test            # self-test del grader (punteggio pieno) + PoC dei binari
```

I valori reali deployati stanno in `overrides.json` (prodotto da `range up`);
`registry.json` resta il fallback/documentazione. Entrambi sono materiale
istruttore, come `services/binaries/solutions/`.
